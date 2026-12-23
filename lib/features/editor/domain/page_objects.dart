// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Compatibility barrel re-exporting shared page objects, sidecar data, and
/// parametric STEM shape geometry from `lib/core/document_model/`.
///
/// Cross-feature callers outside `lib/features/editor/` should import
/// `core/document_model/document_model.dart` directly.
library;

export '../../../core/document_model/page_object.dart';
export '../../../core/document_model/page_object_enums.dart';
export '../../../core/document_model/page_sidecar_data.dart';
export '../../../core/document_model/stem_shape_types.dart';
export '../../../core/document_model/stem_shapes_geometry.dart';
export '../../../core/document_model/text_span_operations.dart';
export '../../../core/document_model/text_style_span.dart';
