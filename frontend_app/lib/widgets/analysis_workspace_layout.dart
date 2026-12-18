import 'package:flutter/material.dart';

/// Responsive frame for the Analysis workspace.
///
/// It owns no playback or data state, so keyed camera/chart children survive
/// width and text-scale changes.
class AnalysisWorkspaceLayout extends StatelessWidget {
  const AnalysisWorkspaceLayout({
    super.key,
    required this.header,
    required this.navigation,
    required this.chart,
    required this.playbackControls,
    this.camera,
    this.cameraHeight = 156,
    required this.cameraExpanded,
  });

  final Widget header;
  final Widget navigation;
  final Widget chart;
  final Widget playbackControls;
  final Widget? camera;
  final double cameraHeight;
  final bool cameraExpanded;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final wide = constraints.maxWidth >= 1200 &&
            constraints.maxHeight >= 600 &&
            textScale < 1.5;
        final visibleCamera = camera != null && cameraExpanded;
        final top = [
          header,
          navigation,
          if (visibleCamera) SizedBox(height: cameraHeight, child: camera),
          playbackControls,
        ];
        if (wide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...top,
              Expanded(child: chart),
            ],
          );
        }

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...top,
              SizedBox(
                height:
                    constraints.maxHeight.isFinite && constraints.maxHeight > 0
                        ? (constraints.maxHeight * 0.72)
                            .clamp(420.0, double.infinity)
                            .toDouble()
                        : 420,
                child: chart,
              ),
            ],
          ),
        );
      },
    );
  }
}
