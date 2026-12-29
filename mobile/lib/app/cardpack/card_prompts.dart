/// The two prompts the app hands to an external assistant (豆包 / 通义千问 …).
///
/// What we want back is the user's own card **cut out of its photo and
/// straightened** — not a background drawn from scratch. So the prompt asks for
/// exactly that: isolate the card, fix the perspective, hand back one clean
/// image at the card ratio.
abstract final class CardSkinPrompts {
  static const String landscape = '''
我会上传一张卡片照片。请把照片里的这张卡单独抠出来，做成一张干净的横版卡面图。

要求：
1. 只输出卡片本身：去掉背景、桌面、手、反光、阴影和边框。
2. 矫正透视：把倾斜、侧拍、弯曲的卡片拉正成正面平视图，边缘拉直，四角变直角。
3. 保留卡面原有内容：图案、颜色、文字、卡号位置都照原样，不要重绘、不要美化、不要新增或删改任何内容，也不要把号码打码。
4. 输出比例严格为 1.586:1（宽:高），卡片充满整张画面，不要留白。
5. 如果上传的是正反两面的照片，请分别输出两张，尺寸和比例完全一致。
6. 输出高清、清晰，不要加水印，不要输出多张拼图。
''';

  static const String portrait = '''
我会上传一张卡片照片。请把照片里的这张卡单独抠出来，做成一张干净的竖版卡面图。

要求：
1. 只输出卡片本身：去掉背景、桌面、手、反光、阴影和边框。
2. 矫正透视：把倾斜、侧拍、弯曲的卡片拉正成正面平视图，边缘拉直，四角变直角。
3. 保留卡面原有内容：图案、颜色、文字、卡号位置都照原样，不要重绘、不要美化、不要新增或删改任何内容，也不要把号码打码。
4. 输出比例严格为 1:1.586（宽:高），卡片充满整张画面，不要留白。
5. 如果上传的是正反两面的照片，请分别输出两张，尺寸和比例完全一致。
6. 输出高清、清晰，不要加水印，不要输出多张拼图。
''';
}
