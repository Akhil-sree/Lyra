import 'package:flutter/material.dart';

import '../theme.dart';

/// Dropdown in the app's filled, rounded field style.
class LyraDropdown<T> extends StatelessWidget {
  final T value;
  final List<T> items;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  const LyraDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.label,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DropdownButtonFormField<T>(
      // The field keeps its own value, so rebuild it when ours changes.
      key: ValueKey(value),
      initialValue: value,
      isExpanded: true, // long language names must not overflow small phones
      items: [
        for (final i in items)
          DropdownMenuItem(
              value: i, child: Text(label(i), overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (v) => v == null ? null : onChanged(v),
      style: theme.textTheme.bodyLarge,
      dropdownColor: theme.colorScheme.surface,
      decoration: InputDecoration(
        filled: true,
        fillColor: Palette.tileHigh,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }
}
