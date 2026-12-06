import 'package:flutter/material.dart';

class SearchableOption<T extends Object> {
  const SearchableOption({
    this.value,
    required this.label,
    this.child,
    this.enabled = true,
  });

  final T? value;
  final String label;
  final Widget? child;
  final bool enabled;
}

class SearchableDropdownFormField<T extends Object> extends FormField<T> {
  SearchableDropdownFormField({
    super.key,
    super.initialValue,
    super.validator,
    required InputDecoration decoration,
    required List<SearchableOption<T>> items,
    required this.onChanged,
  }) : super(
          enabled: onChanged != null && items.isNotEmpty,
          builder: (field) {
            final enabled = field.widget.enabled;
            final selected =
                items.where((item) => item.value == field.value).firstOrNull;

            return InkWell(
              onTap: !enabled
                  ? null
                  : () async {
                      final value = await _pickOption(
                        field.context,
                        title: decoration.labelText ?? 'Select an option',
                        items: items,
                        selected: field.value,
                      );
                      if (value == null ||
                          !field.mounted ||
                          !field.widget.enabled) {
                        return;
                      }
                      field.didChange(value);
                    },
              child: InputDecorator(
                isEmpty: selected == null,
                decoration: decoration.copyWith(
                  enabled: enabled,
                  errorText: field.errorText,
                  suffixIcon: const Icon(Icons.arrow_drop_down),
                ),
                child: Text(
                  selected?.label ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            );
          },
        );

  final ValueChanged<T?>? onChanged;

  @override
  FormFieldState<T> createState() => _SearchableDropdownFormFieldState<T>();
}

class _SearchableDropdownFormFieldState<T extends Object>
    extends FormFieldState<T> {
  SearchableDropdownFormField<T> get dropdown =>
      widget as SearchableDropdownFormField<T>;

  @override
  void didChange(T? value) {
    super.didChange(value);
    dropdown.onChanged?.call(value);
  }

  @override
  void reset() {
    super.reset();
    dropdown.onChanged?.call(value);
  }

  @override
  void didUpdateWidget(covariant SearchableDropdownFormField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialValue != widget.initialValue) {
      setValue(widget.initialValue);
    }
  }
}

class SearchablePopupButton<T extends Object> extends StatelessWidget {
  const SearchablePopupButton({
    super.key,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    this.initialValue,
    this.enabled = true,
    this.icon,
    this.child,
  });

  final String tooltip;
  final List<SearchableOption<T>> items;
  final ValueChanged<T> onSelected;
  final T? initialValue;
  final bool enabled;
  final Widget? icon;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    Future<void> open() async {
      final value = await _pickOption(
        context,
        title: tooltip,
        items: items,
        selected: initialValue,
      );
      if (context.mounted && value != null) onSelected(value);
    }

    if (child != null) {
      return Tooltip(
        message: tooltip,
        child: TextButton(onPressed: enabled ? open : null, child: child!),
      );
    }
    return IconButton(
      tooltip: tooltip,
      onPressed: enabled ? open : null,
      icon: icon ?? const Icon(Icons.more_vert),
    );
  }
}

/// Lists with more options than this open a searchable picker; shorter lists
/// open as a plain dropdown menu, where a search box would only get in the way.
const searchableOptionThreshold = 8;

Future<T?> _pickOption<T extends Object>(
  BuildContext context, {
  required String title,
  required List<SearchableOption<T>> items,
  required T? selected,
}) {
  if (items.length <= searchableOptionThreshold) {
    return _showMenuOptions(context, items: items, selected: selected);
  }
  return _showSearchOptions(
    context,
    title: title,
    items: items,
    selected: selected,
  );
}

Future<T?> _showMenuOptions<T extends Object>(
  BuildContext context, {
  required List<SearchableOption<T>> items,
  required T? selected,
}) {
  final box = context.findRenderObject() as RenderBox;
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  final bottomRight =
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay);
  final width = box.size.width;

  return showMenu<T>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromPoints(
        Offset(topLeft.dx, bottomRight.dy),
        Offset(bottomRight.dx, bottomRight.dy),
      ),
      Offset.zero & overlay.size,
    ),
    constraints: BoxConstraints(
      minWidth: width < 160 ? 160 : width,
      maxWidth: width < 320 ? 320 : width,
    ),
    initialValue: selected,
    items: [
      for (final item in items)
        PopupMenuItem<T>(
          value: item.value,
          enabled: item.enabled && item.value != null,
          child: Row(
            children: [
              Expanded(child: item.child ?? Text(item.label)),
              if (item.value != null && item.value == selected)
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Icon(Icons.check, size: 18),
                ),
            ],
          ),
        ),
    ],
  );
}

Future<T?> _showSearchOptions<T extends Object>(
  BuildContext context, {
  required String title,
  required List<SearchableOption<T>> items,
  required T? selected,
}) {
  var query = '';

  return showDialog<T>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final matches = items
            .where((item) => item.label.toLowerCase().contains(query))
            .toList();
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Search options',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (text) => setState(() {
                    query = text.trim().toLowerCase();
                  }),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: matches.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No matching options'),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: matches.length,
                          itemBuilder: (context, index) {
                            final item = matches[index];
                            final isSelected =
                                item.value != null && item.value == selected;
                            return ListTile(
                              enabled: item.enabled && item.value != null,
                              selected: isSelected,
                              title: item.child ?? Text(item.label),
                              trailing:
                                  isSelected ? const Icon(Icons.check) : null,
                              onTap: item.enabled && item.value != null
                                  ? () => Navigator.of(context).pop(item.value)
                                  : null,
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
          ],
        );
      },
    ),
  );
}
