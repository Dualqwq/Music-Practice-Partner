import 'dart:io';
import 'package:flutter/material.dart';
import 'style.dart';

class SourceDetail extends StatelessWidget {
  const SourceDetail({
    super.key,
    required this.file,
    required this.aspect,
    required this.box,
  });
  final String file;
  final double aspect;
  final Rect box;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 104,
    child: LayoutBuilder(
      builder: (context, size) {
        final h = 34 / box.height.clamp(.002, .3), w = h * aspect;
        final left = (size.maxWidth * .5 - box.center.dx * w).clamp(
          (size.maxWidth - w).clamp(-double.infinity, 0.0),
          0.0,
        );
        final top = (52 - box.center.dy * h).clamp(
          (104 - h).clamp(-double.infinity, 0.0),
          0.0,
        );
        return ClipRect(
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: left,
                top: top,
                width: w,
                height: h,
                child: Image.file(
                  File(file),
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.medium,
                ),
              ),
              Positioned(
                left: left + box.left * w - 15,
                top: top + box.top * h - 14,
                width: box.width * w + 23,
                height: box.height * h + 33,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: accent, width: 2),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
