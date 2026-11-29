import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/design/colors.dart';
import '../../../widgets/safe_local_image.dart';

class ImagePreviewPage extends StatelessWidget {
  final String path;

  const ImagePreviewPage({super.key, required this.path});

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: AppColors.textPrimary,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 4,
                child: Center(
                  // HEIC 先转 JPEG 再显示（引擎直接解 HEIF 会 abort 进程）；
                  // cacheWidth 限制在屏幕物理宽度，几十 MP 的原图不会整张进内存。
                  child: SafeLocalImage(
                    path: path,
                    fit: BoxFit.contain,
                    cacheWidth: (MediaQuery.sizeOf(context).width *
                            MediaQuery.devicePixelRatioOf(context))
                        .round(),
                    placeholder: Icon(
                      Icons.broken_image_outlined,
                      size: 48,
                      color: AppColors.textTertiary,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 44,
              left: 16,
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
                iconSize: 24,
                color: AppColors.textInverse,
                tooltip: '关闭',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
