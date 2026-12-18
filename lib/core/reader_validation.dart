import 'dart:typed_data';
import 'dart:ui' as ui;

/// 僅用於閱讀頁。小檔也可能是正常的線稿，按實際尺寸和縮圖像素判斷。
Future<void> validateReaderImage(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? sample;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width, h = descriptor.height;
    if (w < 50 || h < 50 || w * h < 40000) {
      throw const FormatException('placeholder');
    }
    codec = await descriptor.instantiateCodec(
      targetWidth: 32,
      targetHeight: 32,
    );
    sample = (await codec.getNextFrame()).image;
    final pixels = await sample.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels == null) throw const FormatException('no pixels');
    for (var i = 0; i < pixels.lengthInBytes; i += 4) {
      if (pixels.getUint8(i + 3) > 8 &&
          (pixels.getUint8(i) > 8 ||
              pixels.getUint8(i + 1) > 8 ||
              pixels.getUint8(i + 2) > 8)) {
        return;
      }
    }
    throw const FormatException('blank');
  } finally {
    sample?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
