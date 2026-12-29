// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../library/state/library_providers.dart' show appDirectoriesProvider;
import '../data/elements_repository.dart';
import '../domain/reusable_element.dart';

/// Offline-first repository for reusable vector elements (`<root>/elements/`).
final elementsRepositoryProvider = Provider<ElementsRepository>((ref) {
  final dirs = ref.watch(appDirectoriesProvider);
  return ElementsRepository(directories: dirs);
});

/// Reactive list of all persisted [ReusableElement]s sorted by `updatedAt` desc.
final class ElementsListNotifier extends AsyncNotifier<List<ReusableElement>> {
  int _revision = 0;

  @override
  Future<List<ReusableElement>> build() async {
    final rev = ++_revision;
    final repo = ref.watch(elementsRepositoryProvider);
    final loaded = await repo.listElements();
    if (_revision != rev && state.hasValue) {
      return state.requireValue;
    }
    return loaded;
  }

  /// Reloads the full elements catalog from disk.
  Future<void> reload() async {
    final rev = ++_revision;
    final repo = ref.read(elementsRepositoryProvider);
    final next = await AsyncValue.guard(() => repo.listElements());
    if (ref.mounted && _revision == rev) {
      state = next;
    }
  }

  /// Saves (creates or replaces) [element] and refreshes the in-memory list.
  Future<ReusableElement> saveElement(ReusableElement element) async {
    final rev = ++_revision;
    final repo = ref.read(elementsRepositoryProvider);
    final saved = await repo.saveElement(element);
    if (!ref.mounted) return saved;
    final refreshed = await repo.listElements();
    if (ref.mounted && _revision == rev) {
      state = AsyncData<List<ReusableElement>>(refreshed);
    }
    return saved;
  }

  /// Renames, re-categorizes, or re-tags an existing element by [id].
  Future<ReusableElement?> renameElement(
    String id, {
    required String title,
    String? category,
    List<String>? tags,
  }) async {
    final rev = ++_revision;
    final repo = ref.read(elementsRepositoryProvider);
    final updated = await repo.renameElement(
      id,
      title: title,
      category: category,
      tags: tags,
    );
    if (!ref.mounted) return updated;
    if (updated != null) {
      final refreshed = await repo.listElements();
      if (ref.mounted && _revision == rev) {
        state = AsyncData<List<ReusableElement>>(refreshed);
      }
    }
    return updated;
  }

  /// Deletes an element by [id] and refreshes the list when removed.
  Future<bool> deleteElement(String id) async {
    final rev = ++_revision;
    final repo = ref.read(elementsRepositoryProvider);
    final deleted = await repo.deleteElement(id);
    if (!ref.mounted) return deleted;
    if (deleted) {
      final refreshed = await repo.listElements();
      if (ref.mounted && _revision == rev) {
        state = AsyncData<List<ReusableElement>>(refreshed);
      }
    }
    return deleted;
  }
}

final elementsListProvider =
    AsyncNotifierProvider<ElementsListNotifier, List<ReusableElement>>(
      ElementsListNotifier.new,
    );

/// Current search query in the Elements library UI.
final class ElementsSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) => state = query;

  void clear() => state = '';
}

final elementsSearchQueryProvider =
    NotifierProvider<ElementsSearchQueryNotifier, String>(
      ElementsSearchQueryNotifier.new,
    );

/// Currently selected category filter in the Elements library UI (`null` = All).
final class ElementsSelectedCategoryNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? category) {
    final trimmed = category?.trim();
    state = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  void clear() => state = null;
}

final elementsSelectedCategoryProvider =
    NotifierProvider<ElementsSelectedCategoryNotifier, String?>(
      ElementsSelectedCategoryNotifier.new,
    );

/// Distinct sorted categories derived from [elementsListProvider].
final elementsCategoriesProvider = Provider<List<String>>((ref) {
  final elements = ref.watch(elementsListProvider).asData?.value;
  if (elements == null || elements.isEmpty) return const <String>[];
  return ElementsRepository.extractCategories(elements);
});

/// Elements filtered reactively by [elementsSearchQueryProvider] and
/// [elementsSelectedCategoryProvider].
final filteredElementsProvider = Provider<AsyncValue<List<ReusableElement>>>((
  ref,
) {
  final elementsAsync = ref.watch(elementsListProvider);
  final query = ref.watch(elementsSearchQueryProvider);
  final category = ref.watch(elementsSelectedCategoryProvider);
  return elementsAsync.whenData(
    (elements) => ElementsRepository.filterElements(
      elements,
      query: query,
      category: category,
    ),
  );
});
