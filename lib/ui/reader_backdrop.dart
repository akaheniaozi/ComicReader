import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

class PageBounds extends InheritedWidget {
  const PageBounds({
    super.key,
    required this.size,
    required this.fill,
    required this.soft,
    required super.child,
  });
  final Size size;
  final bool fill, soft;
  static PageBounds? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageBounds>();
  @override
  bool updateShouldNotify(PageBounds old) =>
      old.size != size || old.fill != fill || old.soft != soft;
}

typedef PageTone = ({double aspect, Color top, Color bottom});

Future<PageTone?> samplePage(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final aspect = descriptor.width / descriptor.height;
    codec = await descriptor.instantiateCodec(targetWidth: 8, targetHeight: 8);
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData();
    if (data == null) return null;
    Color tint(int start) {
      int mean(int channel) {
        var sum = 0;
        for (int i = start; i < start + 32; i++) {
          sum += data.getUint8(i * 4 + channel);
        }
        return 10 + (sum / 220).round();
      }

      return Color.fromARGB(255, mean(0), mean(1), mean(2));
    }

    return (aspect: aspect, top: tint(0), bottom: tint(32));
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// 只有短頁需要填補縱向空間。放大時保留單指橫移，雙擊回到整頁後可橫滑翻頁。
class PageBackdrop extends StatefulWidget {
  const PageBackdrop({
    super.key,
    required this.bytes,
    required this.builder,
    required this.bounds,
  });
  final Uint8List bytes;
  final PageBounds bounds;
  final Widget Function(VoidCallback? toggleFit) builder;
  @override
  State<PageBackdrop> createState() => _PageBackdropState();
}

class _PageBackdropState extends State<PageBackdrop> {
  late Future<PageTone?> _sample = samplePage(widget.bytes);
  bool _full = false;
  double _pan = 0;
  @override
  void didUpdateWidget(PageBackdrop old) {
    super.didUpdateWidget(old);
    if (old.bytes != widget.bytes) {
      _sample = samplePage(widget.bytes);
      _full = false;
      _pan = 0;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PageTone?>(
    future: _sample,
    builder: (_, snapshot) {
      final tone = snapshot.data;
      final bounds = widget.bounds;
      final size = bounds.size;
      if (tone == null || tone.aspect <= size.aspectRatio) {
        return widget.builder(null);
      }
      if (bounds.fill) {
        final width = tone.aspect * size.height;
        final edge = (width - size.width) / 2;
        void toggleFit() => setState(() => _full = !_full);
        return SizedBox.fromSize(
          size: size,
          child: _full
              ? Center(child: widget.builder(toggleFit))
              : GestureDetector(
                  onHorizontalDragUpdate: (e) {
                    if (!mounted) return;
                    setState(
                      () => _pan = (_pan + e.delta.dx).clamp(-edge, edge),
                    );
                  },
                  child: ClipRect(
                    child: OverflowBox(
                      minWidth: width,
                      maxWidth: width,
                      child: Transform.translate(
                        offset: Offset(_pan.clamp(-edge, edge), 0),
                        child: widget.builder(toggleFit),
                      ),
                    ),
                  ),
                ),
        );
      }
      return Container(
        width: size.width,
        height: size.height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [tone.top, tone.bottom],
          ),
        ),
        alignment: Alignment.center,
        child: widget.builder(null),
      );
    },
  );
}
