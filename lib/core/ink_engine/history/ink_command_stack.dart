// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../models/stroke.dart';

/// Interface implemented by [PageInkDocument] so commands mutate state
/// deterministically without tight coupling.
abstract interface class InkDocumentTarget {
  void insertStrokesInternal(Iterable<Stroke> strokes);
  void removeStrokeIdsInternal(Iterable<String> strokeIds);
  void replaceStrokesInternal(Iterable<Stroke> strokes);
}

/// Undoable/redoable operation on a [PageInkDocument].
sealed class InkCommand {
  const InkCommand();

  void apply(InkDocumentTarget target);
  void revert(InkDocumentTarget target);
}

final class AddStrokesCommand extends InkCommand {
  AddStrokesCommand(Iterable<Stroke> strokes)
    : strokes = List<Stroke>.unmodifiable(strokes);

  final List<Stroke> strokes;

  @override
  void apply(InkDocumentTarget target) => target.insertStrokesInternal(strokes);

  @override
  void revert(InkDocumentTarget target) =>
      target.removeStrokeIdsInternal(strokes.map((s) => s.id));
}

final class RemoveStrokesCommand extends InkCommand {
  RemoveStrokesCommand(Iterable<Stroke> removedStrokes)
    : removedStrokes = List<Stroke>.unmodifiable(removedStrokes);

  final List<Stroke> removedStrokes;

  @override
  void apply(InkDocumentTarget target) =>
      target.removeStrokeIdsInternal(removedStrokes.map((s) => s.id));

  @override
  void revert(InkDocumentTarget target) =>
      target.insertStrokesInternal(removedStrokes);
}

final class TransformStrokesCommand extends InkCommand {
  TransformStrokesCommand({
    required Iterable<Stroke> before,
    required Iterable<Stroke> after,
  }) : before = List<Stroke>.unmodifiable(before),
       after = List<Stroke>.unmodifiable(after);

  final List<Stroke> before;
  final List<Stroke> after;

  @override
  void apply(InkDocumentTarget target) => target.replaceStrokesInternal(after);

  @override
  void revert(InkDocumentTarget target) =>
      target.replaceStrokesInternal(before);
}

final class ClearPageCommand extends InkCommand {
  ClearPageCommand(Iterable<Stroke> previousStrokes)
    : previousStrokes = List<Stroke>.unmodifiable(previousStrokes);

  final List<Stroke> previousStrokes;

  @override
  void apply(InkDocumentTarget target) =>
      target.removeStrokeIdsInternal(previousStrokes.map((s) => s.id));

  @override
  void revert(InkDocumentTarget target) =>
      target.insertStrokesInternal(previousStrokes);
}

/// Composite undoable command combining optional stroke removals with external
/// page-level side-effects (e.g., deleting preset [ShapePageObject]s together
/// with ink strokes in a single Scribble-to-erase Undo/Redo step, or recording
/// page object mutations in the unified page history).
final class CustomActionCommand extends InkCommand {
  CustomActionCommand({
    Iterable<Stroke> removedStrokes = const <Stroke>[],
    required this.onApply,
    required this.onRevert,
    this.coalesceKey,
  }) : removedStrokes = List<Stroke>.unmodifiable(removedStrokes);

  final List<Stroke> removedStrokes;
  final void Function() onApply;
  final void Function() onRevert;

  /// Optional key allowing consecutive pure-custom mutations (such as typing
  /// characters inside the same text box) to merge into one Undo/Redo step
  /// keeping the original [onRevert] and the latest [onApply].
  final String? coalesceKey;

  @override
  void apply(InkDocumentTarget target) {
    if (removedStrokes.isNotEmpty) {
      target.removeStrokeIdsInternal(removedStrokes.map((s) => s.id));
    }
    onApply();
  }

  @override
  void revert(InkDocumentTarget target) {
    if (removedStrokes.isNotEmpty) {
      target.insertStrokesInternal(removedStrokes);
    }
    onRevert();
  }
}

/// Atomic undoable command replacing strokes shifted vertically by SpaceCut
/// together with optional page-level side effects (such as shifted
/// [PageObject]s) in a single Undo/Redo step.
final class SpaceCutCommand extends InkCommand {
  SpaceCutCommand({
    Iterable<Stroke> beforeStrokes = const <Stroke>[],
    Iterable<Stroke> afterStrokes = const <Stroke>[],
    this.onApplySideEffects,
    this.onRevertSideEffects,
  }) : beforeStrokes = List<Stroke>.unmodifiable(beforeStrokes),
       afterStrokes = List<Stroke>.unmodifiable(afterStrokes);

  final List<Stroke> beforeStrokes;
  final List<Stroke> afterStrokes;
  final void Function()? onApplySideEffects;
  final void Function()? onRevertSideEffects;

  @override
  void apply(InkDocumentTarget target) {
    if (afterStrokes.isNotEmpty) {
      target.replaceStrokesInternal(afterStrokes);
    }
    onApplySideEffects?.call();
  }

  @override
  void revert(InkDocumentTarget target) {
    if (beforeStrokes.isNotEmpty) {
      target.replaceStrokesInternal(beforeStrokes);
    }
    onRevertSideEffects?.call();
  }
}

/// Bounded undo/redo stack for ink commands.
final class InkCommandStack {
  InkCommandStack({this.maxHistory = defaultMaxHistory}) {
    if (maxHistory < 1) {
      throw ArgumentError.value(maxHistory, 'maxHistory', 'Must be at least 1');
    }
  }

  /// Default per-page undo history depth cap tuned for tablet memory budgets.
  static const int defaultMaxHistory = 120;

  final int maxHistory;
  final List<InkCommand> _undoStack = <InkCommand>[];
  final List<InkCommand> _redoStack = <InkCommand>[];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  int get undoLength => _undoStack.length;
  int get redoLength => _redoStack.length;

  void execute(InkCommand command, InkDocumentTarget target) {
    command.apply(target);
    _pushOrCoalesce(command);
  }

  /// Records a command whose effects have already been applied incrementally
  /// (e.g., strokes erased live during an eraser drag, or an object moved/resized
  /// live during a pan gesture).
  void pushApplied(InkCommand command) {
    _pushOrCoalesce(command);
  }

  void _pushOrCoalesce(InkCommand command) {
    if (command is CustomActionCommand &&
        command.coalesceKey != null &&
        command.removedStrokes.isEmpty &&
        _undoStack.isNotEmpty) {
      final previous = _undoStack.last;
      if (previous is CustomActionCommand &&
          previous.coalesceKey == command.coalesceKey &&
          previous.removedStrokes.isEmpty) {
        _undoStack[_undoStack.length - 1] = CustomActionCommand(
          onApply: command.onApply,
          onRevert: previous.onRevert,
          coalesceKey: command.coalesceKey,
        );
        _redoStack.clear();
        return;
      }
    }
    _undoStack.add(command);
    _trimUndoStack();
    _redoStack.clear();
  }

  bool undo(InkDocumentTarget target) {
    if (_undoStack.isEmpty) return false;
    final cmd = _undoStack.removeLast();
    cmd.revert(target);
    _redoStack.add(cmd);
    return true;
  }

  bool redo(InkDocumentTarget target) {
    if (_redoStack.isEmpty) return false;
    final cmd = _redoStack.removeLast();
    cmd.apply(target);
    _undoStack.add(cmd);
    _trimUndoStack();
    return true;
  }

  void _trimUndoStack() {
    final overflow = _undoStack.length - maxHistory;
    if (overflow > 0) {
      _undoStack.removeRange(0, overflow);
    }
  }

  void clear() {
    _undoStack.clear();
    _redoStack.clear();
  }
}
