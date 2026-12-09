import 'dart:typed_data';

import 'package:crop_your_image/crop_your_image.dart';
import 'package:material_ui/material_ui.dart';

class AvatarCropPage extends StatefulWidget {
  const AvatarCropPage({super.key, required this.bytes});
  final Uint8List bytes;

  @override
  State<AvatarCropPage> createState() => _AvatarCropPageState();
}

class _AvatarCropPageState extends State<AvatarCropPage> {
  final _controller = CropController();
  bool _ready = false;
  bool _cropping = false;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_cropping,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('裁剪头像'),
        actions: [
          TextButton(
            onPressed:
                !_ready || _cropping
                    ? null
                    : () {
                      setState(() => _cropping = true);
                      // 保留方形图片内容，以圆形预览；展示层负责圆形裁切。
                      _controller.crop();
                    },
            child: const Text('完成'),
          ),
        ],
      ),
      body: Stack(
        children: [
          Crop(
            image: widget.bytes,
            controller: _controller,
            aspectRatio: 1,
            withCircleUi: true,
            interactive: true,
            progressIndicator: const Center(child: CircularProgressIndicator()),
            onStatusChanged: (status) {
              if (mounted) setState(() => _ready = status == CropStatus.ready);
            },
            onCropped: (result) {
              if (!mounted) return;
              switch (result) {
                case CropSuccess(:final croppedImage):
                  Navigator.of(context).pop(croppedImage);
                case CropFailure():
                  setState(() => _cropping = false);
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('裁剪失败，请调整后重试')));
              }
            },
          ),
          if (_cropping)
            const Positioned.fill(
              child: ColoredBox(
                color: Colors.black38,
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
        ],
      ),
    ),
  );
}
