// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../rendering/page_ink_cache.dart';
import 'input_diagnostics.dart';
import 'page_objects_bridge.dart';

/// Narrow host interface exposed by `CanvasController` to gesture sessions and
/// persistent tool controllers.
abstract interface class CanvasHost {
  PageInkDocument get document;
  PageInkCache get inkCache;
  bool get isWhiteboard;
  ValueNotifier<InputDiagnostics> get diagnostics;
  PageObjectsBridge get pageObjects;
  void notifyActiveLayer();
  void notifyToolbar();
  void bumpCommittedLayer();
}
