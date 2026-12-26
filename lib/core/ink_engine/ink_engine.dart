// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure Dart digital ink engine (zero Flutter UI dependencies).
library;

export 'history/ink_command_stack.dart';
export 'models/geometry.dart';
export 'models/highlighter_tip_geometry.dart';
export 'models/oklch_highlighter_color.dart';
export 'models/page_ink_document.dart';
export 'models/stroke.dart';
export 'models/stroke_point.dart';
export 'models/stroke_style.dart';
export 'pipeline/input_filter.dart';
export 'pipeline/outline_builder.dart';
export 'pipeline/point_decimator.dart';
export 'pipeline/pressure_mapper.dart';
export 'pipeline/stroke_smoother.dart';
export 'serialization/ink_binary_codec.dart';
export 'serialization/ink_format_exceptions.dart';
export 'spatial/quad_tree.dart';
export 'spatial/spatial_index.dart';
export 'tools/eraser_engine.dart';
export 'tools/lasso_engine.dart';
export 'tools/ruler_engine.dart';
export 'tools/scribble_detector.dart';
export 'tools/shape_recognizer.dart';
