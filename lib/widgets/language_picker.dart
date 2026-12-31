import 'package:flutter/material.dart';

import '../services/languages.dart';
import '../theme.dart';

/// Shows the chosen language; tapping it opens a list that can be searched.
class LanguagePicker extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;

  /// Label of an extra first choice, which has the empty code.
  final String? auto;
  const LanguagePicker(
      {super.key, required this.value, required this.onChanged, this.auto});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme.bodyLarge;
    return Material(
      color: Palette.tileHigh,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          final picked = await showModalBottomSheet<String>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            backgroundColor: Palette.tile,
            builder: (_) => _LanguageList(selected: value, auto: auto),
          );
          if (picked != null && picked != value) onChanged(picked);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          child: Row(children: [
            Expanded(
              child: Text(
                  value.isEmpty && auto != null
                      ? auto!
                      : languageOf(value).label,
                  overflow: TextOverflow.ellipsis,
                  style: text),
            ),
            const Icon(Icons.expand_more_rounded, color: Colors.white70),
          ]),
        ),
      ),
    );
  }
}

class _LanguageList extends StatefulWidget {
  final String selected;
  final String? auto;
  const _LanguageList({required this.selected, this.auto});

  @override
  State<_LanguageList> createState() => _LanguageListState();
}

class _LanguageListState extends State<_LanguageList> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme.bodyLarge;
    final q = _query.trim().toLowerCase();
    final codes = [
      if (widget.auto != null && q.isEmpty) '',
      for (final l in lyraLanguages)
        if (l.label.toLowerCase().contains(q)) l.code,
    ];
    return Padding(
      // Above the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .85,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              style: text,
              decoration: const InputDecoration(
                hintText: 'Search languages',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
          Expanded(
            child: codes.isEmpty
                ? Center(child: Text('No language found', style: text))
                : ListView.builder(
                    itemCount: codes.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(
                          codes[i].isEmpty
                              ? widget.auto!
                              : languageOf(codes[i]).label,
                          style: text),
                      trailing: codes[i] == widget.selected
                          ? const Icon(Icons.check_rounded, color: Colors.white)
                          : null,
                      onTap: () => Navigator.pop(context, codes[i]),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}
