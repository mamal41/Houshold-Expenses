// A category filter field: "all categories", or one category - a main
// category (with all of its subcategories) or a single subcategory. Its
// list opens below the field; each main category's subcategories fold in
// and out with the arrow beside it, so the list stays short, and tapping
// the main category's own name picks it.
import 'dart:math';

import 'package:flutter/material.dart';

import 'main.dart';

class CategoryFilterField extends StatefulWidget {
  const CategoryFilterField({
    required this.categories,
    required this.value,
    required this.onChanged,
    this.decoration = const InputDecoration(),
    super.key,
  });

  final List<Category> categories;

  /// The chosen category's id; null: all categories.
  final String? value;
  final ValueChanged<String?> onChanged;
  final InputDecoration decoration;

  /// The open list (for tests).
  static const listKey = ValueKey('categoryFilterList');

  @override
  State<CategoryFilterField> createState() => _CategoryFilterFieldState();
}

class _CategoryFilterFieldState extends State<CategoryFilterField> {
  final _menu = MenuController();

  /// The main categories shown open.
  final _open = <String>{};

  Category? get _chosen {
    for (final c in widget.categories) {
      if (c.id == widget.value) return c;
    }
    return null;
  }

  /// The main category holding the choice opens with the list, so the
  /// choice shows.
  void _showChoice() {
    final parent = _chosen?.parentId;
    if (parent != null) _open.add(parent);
  }

  void _choose(String? id) {
    _menu.close();
    if (id != widget.value) widget.onChanged(id);
  }

  void _toggle(String id) => setState(() => _open.contains(id) ? _open.remove(id) : _open.add(id));

  /// The list's height: what fits below the field, so it doesn't cover it.
  double _maxHeight = 460;

  void _openList() {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
      final below = MediaQuery.sizeOf(context).height - bottom - MediaQuery.paddingOf(context).bottom - 12;
      _maxHeight = below >= 220 ? min(460, below) : 460;
    }
    _menu.open();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, constraints) {
      final width = max(constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0, 260.0);
      return MenuAnchor(
        controller: _menu,
        onOpen: () => setState(_showChoice),
        onClose: () => setState(() {}),
        style: MenuStyle(
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
          minimumSize: WidgetStatePropertyAll(Size(width, 0)),
          maximumSize: WidgetStatePropertyAll(Size(width, _maxHeight)),
        ),
        menuChildren: [
          SizedBox(
            width: width,
            child: Column(key: CategoryFilterField.listKey, mainAxisSize: MainAxisSize.min, children: _rows(context, width)),
          ),
        ],
        builder: (context, menu, _) => InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => menu.isOpen ? menu.close() : _openList(),
          child: InputDecorator(
            decoration: widget.decoration,
            isFocused: menu.isOpen,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _chosen?.name ?? loc('همه‌ی دسته‌بندی‌ها'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Icon(Icons.arrow_drop_down, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      );
    });
  }

  List<Widget> _rows(BuildContext context, double width) {
    final scheme = Theme.of(context).colorScheme;
    int byName(Category a, Category b) => persianCompare(a.name, b.name);
    final rows = <Widget>[
      _row(context, width, id: null, name: loc('همه‌ی دسته‌بندی‌ها'), icon: Icons.apps),
    ];
    for (final type in [TxType.expense, TxType.income]) {
      final tops = widget.categories.where((c) => c.type == type && c.parentId == null).toList()..sort(byName);
      if (tops.isEmpty) continue;
      rows.add(SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 14, 4),
          child: Text(
            type == TxType.expense ? loc('هزینه') : loc('درآمد'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
          ),
        ),
      ));
      for (final top in tops) {
        final children = widget.categories.where((c) => c.type == type && c.parentId == top.id).toList()..sort(byName);
        final open = _open.contains(top.id);
        rows.add(_row(
          context,
          width,
          id: top.id,
          name: top.name,
          icon: iconForCategory(top, widget.categories),
          children: children.length,
          open: open,
        ));
        if (open) {
          for (final c in children) {
            rows.add(_row(context, width, id: c.id, name: c.name, icon: iconForCategory(c, widget.categories), sub: true));
          }
        }
      }
    }
    return rows;
  }

  /// One category in the list: picked with a tap; a main category with
  /// subcategories has the arrow that shows or hides them.
  Widget _row(
    BuildContext context,
    double width, {
    required String? id,
    required String name,
    required IconData icon,
    bool sub = false,
    int children = 0,
    bool open = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final chosen = widget.value == id;
    return SizedBox(
      width: width,
      child: InkWell(
        onTap: () => _choose(id),
        child: Container(
          height: 44,
          color: chosen ? scheme.primary.withValues(alpha: 0.08) : null,
          padding: EdgeInsetsDirectional.only(start: sub ? 44 : 14, end: 4),
          child: Row(
            children: [
              Icon(icon, size: sub ? 18 : 20, color: chosen ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: chosen ? scheme.primary : null, fontWeight: chosen ? FontWeight.w600 : null),
                ),
              ),
              if (chosen) Icon(Icons.check, size: 18, color: scheme.primary),
              if (children > 0)
                IconButton(
                  icon: Icon(open ? Icons.expand_less : Icons.expand_more),
                  tooltip: open ? loc('بستن زیردسته‌ها') : loc('نمایش زیردسته‌ها'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _toggle(id!),
                )
              else
                const SizedBox(width: 40),
            ],
          ),
        ),
      ),
    );
  }
}
