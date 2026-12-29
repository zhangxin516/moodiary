import 'dart:io';
import 'dart:typed_data';

/// Reads an image's pixel size without decoding the pixels.
///
/// The card grid needs one bit — taller than wide, or not — for every cover it
/// shows. Decoding a 12 MP photo for that would be wasteful, so the headers of
/// the formats the picker can produce are parsed directly: JPEG (SOF markers,
/// which already describe the orientation-corrected frame the camera writes),
/// PNG, WebP and GIF.
///
/// Results are cached by path + modification time, so replacing a cover,
/// re-cropping or rotating it (which rewrites the file) is picked up on the next
/// read while repeated list rebuilds stay free.
abstract final class CardImageProbe {
  static final Map<String, _ProbeEntry> _cache = {};

  /// Null when the file is missing, unreadable or an unknown format.
  static Future<ImageSize?> sizeOf(String path) async {
    if (path.trim().isEmpty) return null;
    final file = File(path);
    if (!file.existsSync()) return null;
    final modified = file.lastModifiedSync().microsecondsSinceEpoch;
    final cached = _cache[path];
    if (cached != null && cached.modified == modified) return cached.size;

    ImageSize? size;
    try {
      final bytes = await file.readAsBytes();
      size = _parse(bytes);
    } catch (_) {
      size = null;
    }
    _cache[path] = _ProbeEntry(modified: modified, size: size);
    return size;
  }

  /// Synchronous header parse, exposed for tests.
  static ImageSize? parse(Uint8List bytes) => _parse(bytes);

  static void clearCache() => _cache.clear();

  static ImageSize? _parse(Uint8List bytes) {
    if (bytes.length < 24) return null;
    final jpeg = _jpegSize(bytes);
    if (jpeg != null) return jpeg;
    final png = _pngSize(bytes);
    if (png != null) return png;
    final webp = _webpSize(bytes);
    if (webp != null) return webp;
    return _gifSize(bytes);
  }

  static ImageSize? _jpegSize(Uint8List bytes) {
    if (bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
    var offset = 2;
    while (offset + 9 < bytes.length) {
      if (bytes[offset] != 0xFF) {
        offset++;
        continue;
      }
      final marker = bytes[offset + 1];
      // Standalone markers carry no length field.
      if (marker == 0xD8 ||
          marker == 0x01 ||
          (marker >= 0xD0 && marker <= 0xD7)) {
        offset += 2;
        continue;
      }
      if (offset + 4 > bytes.length) return null;
      final length = (bytes[offset + 2] << 8) | bytes[offset + 3];
      if (length < 2) return null;
      final isSof =
          marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC;
      if (isSof) {
        if (offset + 9 > bytes.length) return null;
        final height = (bytes[offset + 5] << 8) | bytes[offset + 6];
        final width = (bytes[offset + 7] << 8) | bytes[offset + 8];
        if (width == 0 || height == 0) return null;
        return ImageSize(width: width, height: height);
      }
      offset += 2 + length;
    }
    return null;
  }

  static ImageSize? _pngSize(Uint8List bytes) {
    const signature = [0x89, 0x50, 0x4E, 0x47];
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != signature[i]) return null;
    }
    if (bytes.length < 24) return null;
    final width = _u32(bytes, 16);
    final height = _u32(bytes, 20);
    if (width == 0 || height == 0) return null;
    return ImageSize(width: width, height: height);
  }

  static ImageSize? _webpSize(Uint8List bytes) {
    if (bytes.length < 30) return null;
    final riff = String.fromCharCodes(bytes.sublist(0, 4));
    final webp = String.fromCharCodes(bytes.sublist(8, 12));
    if (riff != 'RIFF' || webp != 'WEBP') return null;
    final chunk = String.fromCharCodes(bytes.sublist(12, 16));
    if (chunk == 'VP8X') {
      final width = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
      final height = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
      return ImageSize(width: width, height: height);
    }
    if (chunk == 'VP8 ') {
      final width = (bytes[26] | (bytes[27] << 8)) & 0x3FFF;
      final height = (bytes[28] | (bytes[29] << 8)) & 0x3FFF;
      if (width == 0 || height == 0) return null;
      return ImageSize(width: width, height: height);
    }
    if (chunk == 'VP8L') {
      final bits =
          bytes[21] | (bytes[22] << 8) | (bytes[23] << 16) | (bytes[24] << 24);
      final width = (bits & 0x3FFF) + 1;
      final height = ((bits >> 14) & 0x3FFF) + 1;
      return ImageSize(width: width, height: height);
    }
    return null;
  }

  static ImageSize? _gifSize(Uint8List bytes) {
    if (bytes.length < 10) return null;
    final header = String.fromCharCodes(bytes.sublist(0, 3));
    if (header != 'GIF') return null;
    final width = bytes[6] | (bytes[7] << 8);
    final height = bytes[8] | (bytes[9] << 8);
    if (width == 0 || height == 0) return null;
    return ImageSize(width: width, height: height);
  }

  static int _u32(Uint8List bytes, int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
}

class ImageSize {
  const ImageSize({required this.width, required this.height});

  final int width;
  final int height;

  bool get isPortrait => height > width;

  @override
  String toString() => '${width}x$height';
}

class _ProbeEntry {
  const _ProbeEntry({required this.modified, required this.size});

  final int modified;
  final ImageSize? size;
}
