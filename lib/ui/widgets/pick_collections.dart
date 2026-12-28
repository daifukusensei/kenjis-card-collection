import 'package:material_ui/material_ui.dart';

/// Tick boxes for the collections to back up or restore, all ticked at first.
/// [collections]: name and stats line of each. Returns the ticked
/// positions, or null when cancelled.
Future<Set<int>?> pickCollections(
  BuildContext context, {
  required String title,
  required String action,
  required List<(String, String)> collections,
}) => showDialog<Set<int>>(
  context: context,
  builder: (_) => _PickDialog(title: title, action: action, collections: collections),
);

class _PickDialog extends StatefulWidget {
  const _PickDialog({required this.title, required this.action, required this.collections});

  final String title;
  final String action;
  final List<(String, String)> collections;

  @override
  State<_PickDialog> createState() => _PickDialogState();
}

class _PickDialogState extends State<_PickDialog> {
  late final Set<int> _all = {for (var i = 0; i < widget.collections.length; i++) i};
  late Set<int> _ticked = _all;

  @override
  Widget build(BuildContext context) {
    final all = _ticked.length == _all.length;
    return AlertDialog(
      title: Text(widget.title),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true, // scrolls when there are many
          children: [
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              tristate: true,
              value: all ? true : (_ticked.isEmpty ? false : null),
              title: const Text('All collections'),
              onChanged: (_) => setState(() => _ticked = all ? const {} : _all),
            ),
            const Divider(height: 1),
            for (final (i, (name, stats)) in widget.collections.indexed)
              CheckboxListTile(
                controlAffinity: ListTileControlAffinity.leading,
                value: _ticked.contains(i),
                title: Text(name),
                subtitle: Text(stats),
                onChanged: (on) => setState(
                  () => _ticked = on! ? {..._ticked, i} : _ticked.difference({i}),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: _ticked.isEmpty ? null : () => Navigator.pop(context, _ticked),
          child: Text(widget.action),
        ),
      ],
    );
  }
}
