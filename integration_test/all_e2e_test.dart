// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:integration_test/integration_test.dart';

import 'e2e_intent_and_sync_test.dart';
import 'e2e_notebook_and_pdf_test.dart';

/// Unified E2E entry point that executes all 4 flows in a single app build
/// (avoiding duplicate Gradle `assembleDebug` invocations on Android CI).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerNotebookAndPdfE2eTests();
  registerIntentAndSyncE2eTests();
}
