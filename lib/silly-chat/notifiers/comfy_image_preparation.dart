import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/attachment.dart';

/// 本次请求的画布尺寸；面积包含补白。先限额、向下对齐，再复查。
class ComfyImageSize {
  const ComfyImageSize(this.width, this.height);
  final int width, height;
  @override
  String toString() => '$width×$height';

  static ComfyImageSize fit(int width, int height, int limit, int multiple) {
    if (width < 1 || height < 1 || width > 0x7fffffff || height > 0x7fffffff) {
      throw const FormatException('图片尺寸超出范围');
    }
    final scale = [
      1.0,
      math.sqrt(limit / (width * height)),
      16384 / width,
      16384 / height,
    ].reduce(math.min);
    var w = math.max(multiple, (width * scale / multiple).floor() * multiple);
    var h = math.max(multiple, (height * scale / multiple).floor() * multiple);
    if (w * h > limit) {
      if (w >= h) {
        w = (limit / h / multiple).floor() * multiple;
      } else {
        h = (limit / w / multiple).floor() * multiple;
      }
    }
    if (w < multiple || h < multiple || w * h > limit) {
      throw const FormatException('像素上限不足以满足工作流的尺寸对齐要求');
    }
    return ComfyImageSize(w, h);
  }
}

Future<ComfyImageSize> comfyImageSize(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return ComfyImageSize(descriptor.width, descriptor.height);
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// 首帧等比缩放、居中补不透明白色背景，临时 PNG 不写回原附件。
Future<Uint8List> prepareComfyImage(
  Uint8List bytes,
  ComfyImageSize original,
  ComfyImageSize canvas,
) async {
  final scale = math.min(
    canvas.width / original.width,
    canvas.height / original.height,
  );
  final width = math.max(1, (original.width * scale).round());
  final height = math.max(1, (original.height * scale).round());
  final codec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: width,
    targetHeight: height,
  );
  ui.Image? image;
  ui.Image? rendered;
  ui.Picture? picture;
  try {
    image = (await codec.getNextFrame()).image;
    final recorder = ui.PictureRecorder();
    final drawing = ui.Canvas(recorder);
    drawing.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    drawing.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      ui.Rect.fromLTWH(
        ((canvas.width - width) / 2).floorToDouble(),
        ((canvas.height - height) / 2).floorToDouble(),
        width.toDouble(),
        height.toDouble(),
      ),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    picture = recorder.endRecording();
    rendered = await picture.toImage(canvas.width, canvas.height);
    final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
    if (data == null || data.lengthInBytes > Attachment.maxImageBytes) {
      throw const FormatException('适配后的 PNG 超过 10 MB，请降低像素上限');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    rendered?.dispose();
    picture?.dispose();
    image?.dispose();
    codec.dispose();
  }
}
