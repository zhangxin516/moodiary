import 'package:flutter/services.dart';

import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/cardpack/card_crop_page.dart';
import 'package:moodiary_mobile/app/cardpack/card_face.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_store.dart';
import 'package:moodiary_mobile/app/cardpack/card_prompts.dart';
import 'package:moodiary_mobile/app/cardpack/card_scan_ai.dart';
import 'package:moodiary_mobile/app/cardpack/card_scan_models.dart';
import 'package:moodiary_mobile/app/cardpack/card_templates.dart';
import 'package:moodiary_picker/moodiary_picker.dart';
import 'package:mui/mui.dart';

/// Create or edit a card face.
///
/// The card is a template plus the user's own text: orientation, then a skin,
/// then the fields, with the real renderer running the whole time. No photo
/// cropping is involved — a photo, when the user brings one, is only used as the
/// skin image or as a source for the optional AI text reading.
class CardComposePage extends StatefulWidget {
  const CardComposePage({super.key, this.entry, this.pendingBackground});

  final CardEntry? entry;

  /// A background image already copied into the photo dir (album import).
  final String? pendingBackground;

  @override
  State<CardComposePage> createState() => _CardComposePageState();
}

class _CardComposePageState extends State<CardComposePage> {
  late CardOrientation _orientation =
      widget.entry?.faceOrientation ?? CardOrientation.landscape;

  late String _templateId =
      widget.entry?.templateId ?? CardTemplate.of(_orientation).first.id;

  late final _title = TextEditingController(text: widget.entry?.title ?? '');
  late final _subtitle = TextEditingController(
    text: widget.entry?.subtitle ?? '',
  );
  late final _issuer = TextEditingController(text: widget.entry?.issuer ?? '');
  late final _holder = TextEditingController(
    text: widget.entry?.holderName ?? '',
  );
  late final _number = TextEditingController(text: widget.entry?.number ?? '');
  late final _expiry = TextEditingController(
    text: widget.entry?.expiryLabel ?? '',
  );
  late final _barcode = TextEditingController(
    text: widget.entry?.barcode ?? '',
  );
  late final _note = TextEditingController(text: widget.entry?.note ?? '');

  late String _background =
      widget.entry?.backgroundPath ?? widget.pendingBackground ?? '';

  /// What the expiry field said when the page opened, so an untouched field
  /// keeps the structured dates a card may already carry.
  late final String _originalExpiry = widget.entry?.expiryLabel ?? '';

  bool _reading = false;

  /// Face display: [cardFaceFull] prints the info layer, [cardFaceCover] keeps
  /// the picture clean.
  late String _faceStyle = widget.entry?.faceStyle ?? cardFaceFull;

  /// Text colour: [cardInkAuto] / [cardInkLight] / [cardInkDark].
  late String _inkMode = widget.entry?.inkMode ?? cardInkAuto;

  /// DIY fields, reorderable by long-press drag.
  late final List<_DiyField> _diyFields = [
    for (final field in widget.entry?.fields ?? const <CardField>[])
      _DiyField(name: field.name, value: field.value),
  ];

  List<TextEditingController> get _controllers => [
    _title,
    _subtitle,
    _issuer,
    _holder,
    _number,
    _expiry,
    _barcode,
    _note,
    for (final field in _diyFields) ...[field.nameCtrl, field.valueCtrl],
  ];

  @override
  void initState() {
    super.initState();
    // The preview is the real card, so it has to follow every keystroke — a
    // TextField does not rebuild its siblings on its own.
    for (final controller in _controllers) {
      controller.addListener(_onFieldChanged);
    }
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller
        ..removeListener(_onFieldChanged)
        ..dispose();
    }
    super.dispose();
  }

  CardTemplate get _template =>
      CardTemplate.byId(_templateId) ?? CardTemplate.fallback(_orientation);

  CardFaceData get _data => CardFaceData(
    orientation: _orientation,
    templateId: _templateId,
    title: _title.text,
    subtitle: _subtitle.text,
    issuer: _issuer.text,
    holderName: _holder.text,
    number: _number.text,
    expiry: _expiry.text,
    barcode: _barcode.text,
    backgroundPath: _background,
    showText: _faceStyle != cardFaceCover,
    inkOverride: switch (_inkMode) {
      cardInkLight => cardInkLightColor,
      cardInkDark => cardInkDarkColor,
      _ => null,
    },
  );

  void _chooseOrientation(CardOrientation orientation) {
    if (orientation == _orientation) return;
    setState(() {
      _orientation = orientation;
      // A template only fits its own orientation: fall back to the first one.
      if (_template.orientation != orientation) {
        _templateId = CardTemplate.of(orientation).first.id;
      }
    });
  }

  // ── background skin ───────────────────────────────────────────────────────

  Future<void> _pickBackground() async {
    final images = await MAssetPicker.pickImages(context, maxAssets: 1);
    if (images.isEmpty) return;
    final bytes = await images.first.readAsBytes();
    final path = await CardPackStore.instance.importPhoto(
      bytes,
      suffix: 'skin',
    );
    if (!mounted) return;
    // Every imported picture can be nudged before it becomes the card: the AI
    // crop is never pixel-perfect, and a plain album picture rarely matches.
    await _cropSkin(path);
  }

  /// Secondary crop: pick what part of the image the card shows.
  Future<void> _cropSkin(String path) async {
    final cropped = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) =>
            CardCropPage(sourcePath: path, aspectRatio: _orientation.ratio),
      ),
    );
    if (!mounted) return;
    setState(() => _background = cropped ?? path);
  }

  // ── optional AI text reading ──────────────────────────────────────────────

  /// Reads the text off the card's own picture and fills the blanks.
  ///
  /// The picture already on the card is the input — no second picker. It only
  /// falls back to the album when the card has no picture at all yet, and it
  /// never crops or replaces the image.
  Future<void> _readFromPhoto() async {
    if (_reading) return;
    final l10n = context.l10n.app;
    var path = _background.isNotEmpty
        ? _background
        : (widget.entry?.coverPath ?? '');
    if (path.isEmpty) {
      final images = await MAssetPicker.pickImages(context, maxAssets: 1);
      if (images.isEmpty) return;
      final bytes = await images.first.readAsBytes();
      path = await CardPackStore.instance.importPhoto(bytes, suffix: 'photo');
      if (!mounted) return;
    }
    final source = path;
    setState(() {
      _reading = true;
      if (_background.isEmpty) _background = source;
    });
    try {
      final result = await CardScanAi.extract(frontPath: path);
      if (!mounted) return;
      setState(() {
        if (_title.text.trim().isEmpty) {
          _title.text = result.combined.title.isNotEmpty
              ? result.combined.title
              : result.front.title;
        }
        if (_number.text.trim().isEmpty) {
          _number.text = _valueOf(result, const ['卡号', 'number', '编号', '账号']);
        }
        if (_issuer.text.trim().isEmpty) {
          _issuer.text = _valueOf(result, const ['机构', '银行', '发行', '公司']);
        }
        if (_subtitle.text.trim().isEmpty) {
          _subtitle.text = result.combined.cardType;
        }
        if (_expiry.text.trim().isEmpty) {
          _expiry.text = _valueOf(result, const [
            '有效',
            '到期',
            'expiry',
            'valid',
          ]);
        }
      });
      toast.success(message: l10n.cardScanExtractDone);
    } on CardScanException catch (exception) {
      if (!mounted) return;
      toast.error(
        message: exception.reason == 'notConfigured'
            ? l10n.cardPackNoModel
            : l10n.cardScanExtractFailed,
      );
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  String _valueOf(CardScanResult result, List<String> keys) {
    for (final field in [
      ...result.combined.fields,
      ...result.front.fields,
      ...result.back.fields,
    ]) {
      final name = field.name.toLowerCase();
      if (keys.any(name.contains) && field.value.trim().isNotEmpty) {
        return field.value.trim();
      }
    }
    return '';
  }

  // ── save ──────────────────────────────────────────────────────────────────

  void _save() {
    final store = CardPackStore.instance;
    final expiryText = _expiry.text.trim();
    final expiryUntouched = expiryText == _originalExpiry;
    final existing = widget.entry;

    final fields = {
      'title': _title.text.trim(),
      'subtitle': _subtitle.text.trim(),
      'issuer': _issuer.text.trim(),
      'holderName': _holder.text.trim(),
      'number': _number.text.trim(),
      'barcode': _barcode.text.trim(),
      'note': _note.text.trim(),
      'expiry': expiryUntouched ? (existing?.expiry ?? '') : expiryText,
      'expiryMode': expiryUntouched
          ? (existing?.expiryMode ?? cardExpiryNone)
          : cardExpiryNone,
    };

    if (existing == null) {
      store.insert(
        title: fields['title']!,
        number: fields['number']!,
        expiry: fields['expiry']!,
        expiryMode: fields['expiryMode']!,
        note: fields['note']!,
        fields: _collectFields(),
        frontPath: '',
        backPath: '',
        displayOrientation: _orientation.id,
        templateId: _templateId,
        backgroundPath: _background,
        subtitle: fields['subtitle']!,
        issuer: fields['issuer']!,
        holderName: fields['holderName']!,
        barcode: fields['barcode']!,
        faceStyle: _faceStyle,
        inkMode: _inkMode,
      );
    } else {
      store.update(
        existing.copyWith(
          title: fields['title']!,
          number: fields['number']!,
          expiry: fields['expiry']!,
          expiryMode: fields['expiryMode']!,
          expiryStart: expiryUntouched ? existing.expiryStart : '',
          expiryEnd: expiryUntouched ? existing.expiryEnd : '',
          note: fields['note']!,
          fields: _collectFields(),
          displayOrientation: _orientation.id,
          templateId: _templateId,
          backgroundPath: _background,
          subtitle: fields['subtitle']!,
          issuer: fields['issuer']!,
          holderName: fields['holderName']!,
          barcode: fields['barcode']!,
          faceStyle: _faceStyle,
          inkMode: _inkMode,
        ),
      );
    }
    Navigator.of(context).pop(true);
  }

  /// The DIY rows, in their current (draggable) order.
  List<CardField> _collectFields() => [
    for (final draft in _diyFields)
      CardField(
        name: draft.nameCtrl.text.trim(),
        value: draft.valueCtrl.text.trim(),
      ),
  ].where((field) => !field.isEmpty).toList();

  void _addDiyField() {
    setState(() {
      final field = _DiyField();
      field.nameCtrl.addListener(_onFieldChanged);
      field.valueCtrl.addListener(_onFieldChanged);
      _diyFields.add(field);
    });
  }

  void _removeDiyField(int index) {
    setState(() {
      _diyFields.removeAt(index).dispose();
    });
  }

  void _reorderDiyFields(int oldIndex, int newIndex) {
    setState(() {
      final field = _diyFields.removeAt(oldIndex);
      _diyFields.insert(newIndex, field);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.entry == null ? l10n.cardPackAdd : l10n.cardPackEdit,
        ),
        actions: [TextButton(onPressed: _save, child: Text(l10n.cardPackSave))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // Live preview: the same renderer the grid and the detail page use.
          // A fixed height plus a centred child makes the card shrink to that
          // height instead of overflowing the form.
          SizedBox(
            height: _orientation == CardOrientation.portrait ? 320 : 210,
            child: Center(child: CardFace(data: _data)),
          ),
          const SizedBox(height: 16),
          _label(context, l10n.cardOrientTitle),
          MSegmentGroup(
            height: 38,
            children: [
              MSegment(
                selected: _orientation == CardOrientation.landscape,
                onTap: () => _chooseOrientation(CardOrientation.landscape),
                semanticLabel: l10n.cardOrientLandscape,
                child: Text(l10n.cardOrientLandscape),
              ),
              MSegment(
                selected: _orientation == CardOrientation.portrait,
                onTap: () => _chooseOrientation(CardOrientation.portrait),
                semanticLabel: l10n.cardOrientPortrait,
                child: Text(l10n.cardOrientPortrait),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _label(context, l10n.cardTemplateTitle),
          SizedBox(
            // Portrait chips are taller than they are wide: size the strip by the
            // tallest chip so nothing gets clipped.
            height: _orientation == CardOrientation.portrait ? 128 : 96,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: CardTemplate.of(_orientation).length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final template = CardTemplate.of(_orientation)[index];
                return _TemplateChip(
                  template: template,
                  selected: template.id == _templateId,
                  onTap: () => setState(() => _templateId = template.id),
                );
              },
            ),
          ),
          const SizedBox(height: 18),
          _label(context, l10n.cardSkinTitle),
          MGlassCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.cardSkinHint,
                  style: context.theme.typography.labelSmall.onSurfaceVariant,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _pickBackground,
                        icon: const Icon(LucideIcons.imagePlus, size: 18),
                        label: Text(l10n.cardSkinPick),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _openExternalAi,
                        icon: const Icon(LucideIcons.sparkles, size: 18),
                        label: Text(l10n.cardSkinExternalAi),
                      ),
                    ),
                  ],
                ),
                if (_background.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.cardSkinApplied,
                            style: context
                                .theme
                                .typography
                                .labelSmall
                                .onSurfaceVariant,
                          ),
                        ),
                        TextButton(
                          onPressed: () => _cropSkin(_background),
                          child: Text(l10n.cardCropAdjust),
                        ),
                        TextButton(
                          onPressed: () => setState(() => _background = ''),
                          child: Text(l10n.cardSkinRemove),
                        ),
                      ],
                    ),
                  ),
                const Divider(height: 24),
                TextButton.icon(
                  onPressed: _reading ? null : _readFromPhoto,
                  icon: _reading
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(LucideIcons.scanText, size: 18),
                  label: Text(l10n.cardReadFromPhoto),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _label(context, l10n.cardFaceStyleTitle),
          MSegmentGroup(
            height: 36,
            children: [
              MSegment(
                selected: _faceStyle == cardFaceFull,
                onTap: () => setState(() => _faceStyle = cardFaceFull),
                semanticLabel: l10n.cardFaceStyleFull,
                child: Text(l10n.cardFaceStyleFull),
              ),
              MSegment(
                selected: _faceStyle == cardFaceCover,
                onTap: () => setState(() => _faceStyle = cardFaceCover),
                semanticLabel: l10n.cardFaceStyleCover,
                child: Text(l10n.cardFaceStyleCover),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _label(context, l10n.cardInkTitle),
          MSegmentGroup(
            height: 36,
            children: [
              MSegment(
                selected: _inkMode == cardInkAuto,
                onTap: () => setState(() => _inkMode = cardInkAuto),
                semanticLabel: l10n.cardInkAuto,
                child: Text(l10n.cardInkAuto),
              ),
              MSegment(
                selected: _inkMode == cardInkLight,
                onTap: () => setState(() => _inkMode = cardInkLight),
                semanticLabel: l10n.cardInkLight,
                child: Text(l10n.cardInkLight),
              ),
              MSegment(
                selected: _inkMode == cardInkDark,
                onTap: () => setState(() => _inkMode = cardInkDark),
                semanticLabel: l10n.cardInkDark,
                child: Text(l10n.cardInkDark),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 2),
            child: Text(
              l10n.cardInkHint,
              style: context.theme.typography.labelSmall.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 18),
          _label(context, l10n.cardInfoTitle),
          _Input(label: l10n.cardPackTitleField, controller: _title),
          _Input(label: l10n.cardSubtitleField, controller: _subtitle),
          _Input(label: l10n.cardIssuerField, controller: _issuer),
          _Input(label: l10n.cardHolderField, controller: _holder),
          _Input(
            label: l10n.cardPackNumberField,
            controller: _number,
            keyboardType: TextInputType.text,
          ),
          _Input(label: l10n.cardExpireField, controller: _expiry),
          _Input(
            label: l10n.cardBarcodeField,
            controller: _barcode,
            hint: l10n.cardBarcodeHint,
          ),
          _Input(label: l10n.cardPackNoteField, controller: _note, maxLines: 3),
          const SizedBox(height: 4),
          _label(context, l10n.cardDiyFieldsTitle),
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Text(
              l10n.cardDiyFieldsHint,
              style: context.theme.typography.labelSmall.onSurfaceVariant,
            ),
          ),
          if (_diyFields.isNotEmpty)
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: _diyFields.length,
              onReorderItem: _reorderDiyFields,
              itemBuilder: (context, index) {
                final field = _diyFields[index];
                // The drag lives on the grip: a long press on the row itself
                // belongs to the text fields (select / paste), so wrapping the
                // whole row would make text editing impossible.
                return Padding(
                  key: ObjectKey(field),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: _Input(
                          label: l10n.cardDiyFieldName,
                          controller: field.nameCtrl,
                          dense: true,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 6,
                        child: _Input(
                          label: l10n.cardDiyFieldValue,
                          controller: field.valueCtrl,
                          dense: true,
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.cardDiyFieldRemove,
                        onPressed: () => _removeDiyField(index),
                        icon: const Icon(LucideIcons.x, size: 18),
                      ),
                      ReorderableDelayedDragStartListener(
                        index: index,
                        child: const Padding(
                          padding: EdgeInsets.only(left: 2, right: 4),
                          child: Icon(LucideIcons.gripVertical, size: 18),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          OutlinedButton.icon(
            onPressed: _addDiyField,
            icon: const Icon(LucideIcons.plus, size: 18),
            label: Text(l10n.cardDiyFieldAdd),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(left: 2, bottom: 6),
    child: Text(
      text,
      style: context.theme.typography.labelMedium.onSurfaceVariant,
    ),
  );

  // ── external AI sheet ─────────────────────────────────────────────────────

  Future<void> _openExternalAi() async {
    final action = await MSheet.show<String>(
      context,
      builder: (sheetContext) => _ExternalAiSheet(orientation: _orientation),
    );
    if (action == 'import') await _pickBackground();
  }
}

/// Template thumbnail: the real face at small size, so what you pick is what
/// you get.
class _TemplateChip extends StatelessWidget {
  const _TemplateChip({
    required this.template,
    required this.selected,
    required this.onTap,
  });

  final CardTemplate template;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    // Keep every chip inside the strip: wide chips are 128 across, tall ones
    // are as wide as their own ratio allows.
    final width = template.orientation == CardOrientation.landscape
        ? 128.0
        : 120.0 / kCardLandscapeRatio;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: width,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? colors.primary : Colors.transparent,
            width: 2,
          ),
        ),
        child: CardFace(
          data: CardFaceData(
            orientation: template.orientation,
            templateId: template.id,
            title: 'CARD',
            number: '0000 0000',
          ),
        ),
      ),
    );
  }
}

/// The "generate the skin outside the app" help sheet: what to do, the two
/// prompts to copy, and the door back in.
class _ExternalAiSheet extends StatelessWidget {
  const _ExternalAiSheet({required this.orientation});

  final CardOrientation orientation;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final typography = context.theme.typography;
    final prompt = orientation == CardOrientation.landscape
        ? CardSkinPrompts.landscape
        : CardSkinPrompts.portrait;
    return MSheetScaffold<String>(
      title: l10n.cardSkinExternalTitle,
      subtitle: l10n.cardSkinExternalSubtitle,
      actions: [MAction(label: context.muiL10n.cancel)],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final line in [
            l10n.cardSkinExternalTip1,
            l10n.cardSkinExternalTip2,
            l10n.cardSkinExternalTip3,
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 5, right: 6),
                    child: Icon(
                      LucideIcons.dot,
                      size: 12,
                      color: context.theme.colors.onSurfaceVariant,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      line,
                      style: typography.bodySmall.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          MGlassCard(
            padding: const EdgeInsets.all(12),
            child: Text(
              prompt,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: typography.labelSmall.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: prompt));
              if (context.mounted) {
                toast.success(message: l10n.cardSkinPromptCopied);
              }
            },
            icon: const Icon(LucideIcons.copy, size: 18),
            label: Text(
              orientation == CardOrientation.landscape
                  ? l10n.cardSkinCopyLandscape
                  : l10n.cardSkinCopyPortrait,
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).pop('import'),
            icon: const Icon(LucideIcons.upload, size: 18),
            label: Text(l10n.cardSkinImport),
          ),
        ],
      ),
    );
  }
}

class _Input extends StatelessWidget {
  const _Input({
    required this.label,
    required this.controller,
    this.maxLines = 1,
    this.hint,
    this.keyboardType,
    this.dense = false,
  });

  final String label;
  final TextEditingController controller;
  final int maxLines;
  final String? hint;
  final TextInputType? keyboardType;

  /// Tight padding for rows that sit side by side (the DIY fields).
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: dense ? 0 : 14),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        keyboardType: keyboardType,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}

/// One DIY field: a name and a value the user invented.
class _DiyField {
  _DiyField({String name = '', String value = ''})
    : nameCtrl = TextEditingController(text: name),
      valueCtrl = TextEditingController(text: value);

  final TextEditingController nameCtrl;
  final TextEditingController valueCtrl;

  void dispose() {
    nameCtrl.dispose();
    valueCtrl.dispose();
  }
}
