import 'package:flutter/material.dart';

import '../l10n/localization.dart';
import '../services/data_transfer_service.dart';
import 'app_bottom_sheet.dart';
import 'app_selection_tile.dart';
import 'selection_sheet.dart';

Future<Set<DataCategory>?> showDataTransferSheet(
  BuildContext context, {
  required String title,
  required String actionLabel,
  required Set<DataCategory> availableCategories,
}) => showAppBottomSheet<Set<DataCategory>>(
  context: context,
  shape: SelectionSheet.shape,
  builder: (_, scrollController) => _DataTransferSheet(
    title: title,
    actionLabel: actionLabel,
    availableCategories: availableCategories,
    scrollController: scrollController,
  ),
);

class _DataTransferSheet extends StatefulWidget {
  final String title;
  final String actionLabel;
  final Set<DataCategory> availableCategories;
  final ScrollController scrollController;

  const _DataTransferSheet({
    required this.title,
    required this.actionLabel,
    required this.availableCategories,
    required this.scrollController,
  });

  @override
  State<_DataTransferSheet> createState() => _DataTransferSheetState();
}

class _DataTransferSheetState extends State<_DataTransferSheet> {
  late final Set<DataCategory> _selected;

  @override
  void initState() {
    super.initState();
    _selected = Set<DataCategory>.of(widget.availableCategories);
  }

  bool? get _allState {
    if (_selected.isEmpty) return false;
    if (_selected.length == widget.availableCategories.length) return true;
    return null;
  }

  void _toggleAll() {
    setState(() {
      if (_selected.length == widget.availableCategories.length) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(widget.availableCategories);
      }
    });
  }

  void _toggleCategory(DataCategory category) {
    setState(() {
      if (!_selected.remove(category)) {
        _selected.add(category);
      }
    });
  }

  String _categoryLabel(DataCategory category, AppLocalizations l10n) =>
      switch (category) {
        DataCategory.settings => l10n.settings,
        DataCategory.savedHadiths => l10n.savedHadiths,
        DataCategory.savedFilters => l10n.savedFilters,
        DataCategory.searchHistory => l10n.searchHistory,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SelectionSheet(
      title: widget.title,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ListView(
              controller: widget.scrollController,
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 8),
              children: [
                AppSelectionTile(
                  key: const Key('data-transfer-all'),
                  title: Text(l10n.allData),
                  selected: _allState,
                  multiple: true,
                  onTap: widget.availableCategories.isEmpty ? null : _toggleAll,
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                  child: Divider(height: 1),
                ),
                for (final category in DataCategory.values)
                  AppSelectionTile(
                    key: Key('data-transfer-${category.key}'),
                    title: Text(_categoryLabel(category, l10n)),
                    selected: _selected.contains(category),
                    multiple: true,
                    onTap: widget.availableCategories.contains(category)
                        ? () => _toggleCategory(category)
                        : null,
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('data-transfer-confirm'),
                onPressed: _selected.isEmpty
                    ? null
                    : () => Navigator.pop(
                        context,
                        Set<DataCategory>.unmodifiable(_selected),
                      ),
                child: Text(widget.actionLabel),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
