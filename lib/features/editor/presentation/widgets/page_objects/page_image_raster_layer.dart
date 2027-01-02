// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../../../core/logging/local_log_service.dart';
import '../../../domain/page_model.dart';
import '../../../domain/page_objects.dart';
import '../../../domain/space_cut.dart';

/// Maximum decoded image dimension (longest edge in pixels) uploaded to the
/// GPU for imported [ImagePageObject] rasters, bounding memory on high-MP
/// camera photos without upscaling smaller images.
const int kMaxDecodedImageDimensionPx = 2048;

/// Non-interactive raster layer rendering [ImagePageObject] bitmaps beneath
/// committed & live ink layers so users can write and highlight directly on top
/// of imported screenshots, diagrams, and photos while selection borders and
/// handles remain interactive in `PageObjectsLayer` above ink.
class PageImageRasterLayer extends StatelessWidget {
  const PageImageRasterLayer({
    super.key,
    required this.page,
    required this.resolveImageFile,
    this.hiddenObjectIds = const <String>{},
  });

  final EditorPageSession page;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final Set<String> hiddenObjectIds;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: page.sidecarRevision,
      builder: (context, _, _) {
        final images = <ImagePageObject>[
          for (final obj in page.objects)
            if (obj is ImagePageObject && !hiddenObjectIds.contains(obj.id))
              obj,
        ];
        if (images.isEmpty) return const SizedBox.shrink();

        return IgnorePointer(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final img in images)
                Positioned(
                  key: ValueKey('img_raster_${img.id}'),
                  left: img.x,
                  top: img.y,
                  width: img.width,
                  height: img.height,
                  child: ValueListenableBuilder<SpaceCutPreviewState?>(
                    valueListenable: page.canvasController.spaceCutPreview,
                    child: Transform.rotate(
                      angle: img.rotationRadians,
                      alignment: Alignment.center,
                      child: _ImageRasterTile(
                        image: img,
                        resolveImageFile: resolveImageFile,
                      ),
                    ),
                    builder: (context, preview, child) {
                      final dy =
                          (preview != null &&
                              preview.affectedObjectIds.contains(img.id))
                          ? preview.deltaY
                          : 0.0;
                      if (dy == 0.0) return child!;
                      return Transform.translate(
                        offset: Offset(0.0, dy),
                        child: child,
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ImageRasterTile extends StatefulWidget {
  const _ImageRasterTile({required this.image, required this.resolveImageFile});

  final ImagePageObject image;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;

  @override
  State<_ImageRasterTile> createState() => _ImageRasterTileState();
}

class _ImageRasterTileState extends State<_ImageRasterTile> {
  File? _resolvedFile;
  String? _resolvedKey;
  bool _hasResolvedKey = false;
  DateTime? _resolvedModified;
  int? _resolvedSize;
  int _fileRevision = 0;
  bool _checkingStat = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadIfNeeded());
  }

  @override
  void didUpdateWidget(covariant _ImageRasterTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    unawaited(_loadIfNeeded());
  }

  Future<void> _loadIfNeeded() async {
    final img = widget.image;
    final key = '${img.imageRelPath}|${img.fallbackAbsPath}';
    if (_hasResolvedKey && _resolvedKey == key) {
      final existing = _resolvedFile;
      if (existing != null) {
        await _refreshIfFileChanged(existing, key);
      }
      return;
    }
    _resolvedKey = key;
    _hasResolvedKey = true;
    try {
      final file = await widget.resolveImageFile(img);
      if (!mounted || _resolvedKey != key) return;
      FileStat? stat;
      if (file != null) {
        try {
          stat = await file.stat();
        } catch (e, st) {
          LocalLogService.instance.recordError(
            e,
            st,
            context: 'PageImageRasterLayer.stat',
          );
        }
      }
      if (!mounted || _resolvedKey != key) return;
      setState(() {
        _resolvedFile = file;
        _resolvedModified = stat?.modified;
        _resolvedSize = stat?.size;
      });
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'PageImageRasterLayer.resolveImageFile',
      );
      if (!mounted || _resolvedKey != key) return;
      setState(() {
        _resolvedFile = null;
        _resolvedModified = null;
        _resolvedSize = null;
      });
    }
  }

  Future<void> _refreshIfFileChanged(File file, String key) async {
    if (_checkingStat) return;
    _checkingStat = true;
    try {
      final stat = await file.stat();
      if (!mounted || _resolvedKey != key) return;
      if (stat.type == FileSystemEntityType.notFound) {
        setState(() {
          _resolvedFile = null;
          _resolvedModified = null;
          _resolvedSize = null;
        });
        return;
      }
      if (stat.modified != _resolvedModified || stat.size != _resolvedSize) {
        final rawProvider = FileImage(file);
        final resizedProvider = ResizeImage(
          rawProvider,
          width: kMaxDecodedImageDimensionPx,
          height: kMaxDecodedImageDimensionPx,
          policy: ResizeImagePolicy.fit,
        );
        await resizedProvider.evict();
        await rawProvider.evict();
        if (!mounted || _resolvedKey != key) return;
        setState(() {
          _resolvedModified = stat.modified;
          _resolvedSize = stat.size;
          _fileRevision++;
        });
      }
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'PageImageRasterLayer.refreshStat',
      );
    } finally {
      _checkingStat = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = _resolvedFile;
    if (file == null) {
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFFE2E8F0),
          borderRadius: BorderRadius.circular(4),
        ),
        child: const Center(
          child: Icon(Icons.image_outlined, color: Color(0xFF64748B), size: 28),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Image(
        key: ValueKey('raster_img_${file.path}_$_fileRevision'),
        image: ResizeImage(
          FileImage(file),
          width: kMaxDecodedImageDimensionPx,
          height: kMaxDecodedImageDimensionPx,
          policy: ResizeImagePolicy.fit,
        ),
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const Center(
          child: Icon(Icons.broken_image_outlined, color: Color(0xFFEF4444)),
        ),
      ),
    );
  }
}
