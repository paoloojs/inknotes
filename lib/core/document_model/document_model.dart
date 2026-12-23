// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure-Dart shared document models (`PageObject`, `PageSidecarData`,
/// `PageConflictMetadata`, `PageStyle`, and parametric STEM shape geometry).
///
/// Unidirectional dependency boundary: feature modules (`editor`, `library`,
/// `sync`, `elements`) depend on `core/document_model/`, never vice versa.
library;

export 'page_conflict_metadata.dart';
export 'page_object.dart';
export 'page_object_enums.dart';
export 'page_sidecar_data.dart';
export 'page_style.dart';
export 'stem_shape_types.dart';
export 'stem_shapes_geometry.dart';
export 'text_span_operations.dart';
export 'text_style_span.dart';
