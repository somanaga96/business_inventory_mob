import 'package:flutter/material.dart';

class ResponsivePage extends StatelessWidget {
  const ResponsivePage({
    super.key,
    required this.children,
    this.horizontalPaddingFactor = .05,
    this.bottomPaddingFactor = .12,
  });

  final List<Widget> children;
  final double horizontalPaddingFactor;
  final double bottomPaddingFactor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = MediaQuery.sizeOf(context);
        final width = constraints.hasBoundedWidth ? constraints.maxWidth : size.width;
        final height = constraints.hasBoundedHeight ? constraints.maxHeight : size.height;
        final horizontal = (width * horizontalPaddingFactor).clamp(8.0, 32.0).toDouble();
        final top = (height * .03).clamp(8.0, 24.0).toDouble();
        final bottom = (height * bottomPaddingFactor).clamp(12.0, 96.0).toDouble();
        return SafeArea(
          top: false,
          child: ListView(
            padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, bottom),
            children: children,
          ),
        );
      },
    );
  }
}
