import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import '../../data/models.dart';
import '../../providers.dart';
import '../../settings/app_settings.dart';
import 'dialogs.dart';
import 'owned_rows.dart';

/// Where Add and Move or copy put cards: a collection, or a new one that is
/// only made once the dialog (and its confirm question) is answered, so
/// Cancel leaves nothing behind.
class Target {
  const Target(int this.id) : newName = null;
  const Target.create(String this.newName) : id = null;

  final int? id;

  /// Trimmed, and no other collection's name.
  final String? newName;

  String nameIn(OwnedRows where) => newName ?? where.collectionName(id!);

  /// Copies of [variant] there now.
  int countIn(OwnedRows where, CardVariant variant) => id == null ? 0 : where.countIn(id!, variant);

  /// The collection's id; a new one is made now, as Home makes it.
  Future<int> resolve(ProviderContainer container) async {
    if (id case final id?) return id;
    final made = await container
        .read(collectionRepositoryProvider)
        .createCollection(newName!, view: container.read(settingsProvider).defaultView);
    container.invalidate(collectionsProvider);
    return made;
  }
}

/// The collection already called [name], upper and lower case aside, as
/// restoring a backup matches them. Two of one name couldn't be told apart in
/// To, From or a message, so no dialog makes a second one.
String? takenName(String name, Iterable<Collection> collections) {
  final wanted = name.trim().toLowerCase();
  return collections.where((c) => c.name.trim().toLowerCase() == wanted).firstOrNull?.name;
}

String takenMessage(String name) => 'You already have a collection named “$name”';

/// To: the collections to pick from, then "New collection…", which turns the
/// field into a text field for its name, in the same dialog (user:
/// no dialog over a dialog, as Material says). ✕ goes back to the list. With
/// nothing to pick it is that text field from the start.
class TargetField extends StatefulWidget {
  const TargetField({
    super.key,
    required this.entries,
    required this.collections,
    required this.value,
    required this.onChanged,
  });

  final List<DropdownMenuItem<int>> entries;

  /// Every collection, also those not in [entries] (Move's From): a new name
  /// must differ from all. Null while they load.
  final List<Collection>? collections;

  /// The entry picked.
  final int? value;

  /// Given null: nothing picked, or no usable name yet. Itself null: [value]
  /// can't be changed.
  final ValueChanged<Target?>? onChanged;

  @override
  State<TargetField> createState() => _TargetFieldState();
}

class _TargetFieldState extends State<TargetField> {
  static const _new = -1;

  final _name = TextEditingController();
  bool _typing = false;

  /// What was picked before "New collection…", for ✕.
  int? _before;

  /// Set as the name changes, not while building: the collection just made
  /// would count as taken while the dialog closes.
  String? _taken;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _named(String text) {
    final name = text.trim();
    setState(() {
      _typing = true;
      _taken = takenName(name, widget.collections ?? const []);
    });
    widget.onChanged?.call(name.isEmpty || _taken != null ? null : Target.create(name));
  }

  void _pick(int id) {
    if (id != _new) return widget.onChanged?.call(Target(id));
    _before = widget.value;
    _named('');
  }

  void _backToList() {
    _name.clear();
    setState(() {
      _typing = false;
      _taken = null;
    });
    widget.onChanged?.call(_before == null ? null : Target(_before!));
  }

  @override
  Widget build(BuildContext context) {
    final nothing = widget.entries.isEmpty && widget.collections != null;
    if (!_typing && !nothing) {
      final primary = Theme.of(context).colorScheme.primary;
      return LabeledDropdown<int>(
        label: 'To',
        value: widget.value,
        hint: 'Pick a collection',
        items: [
          ...widget.entries,
          DropdownMenuItem(
            value: _new,
            child: Row(
              children: [
                Icon(Icons.add, size: 20, color: primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('New collection…', overflow: TextOverflow.ellipsis, style: TextStyle(color: primary)),
                ),
              ],
            ),
          ),
        ],
        onChanged: widget.collections == null || widget.onChanged == null ? null : _pick,
      );
    }
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    return TextField(
      key: const ValueKey('new-collection-name'),
      controller: _name,
      // Asked for: the keyboard comes. Not when the dialog just opened.
      autofocus: _typing,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.done,
      // Keeps "After" in view above the keyboard; landscape has no room.
      scrollPadding: portrait ? const EdgeInsets.fromLTRB(20, 20, 20, 130) : const EdgeInsets.all(20),
      decoration: InputDecoration(
        labelText: 'To: new collection',
        hintText: 'Name',
        error: fieldError(_taken == null ? null : takenMessage(_taken!)),
        border: const OutlineInputBorder(),
        suffixIcon: nothing
            ? null
            : IconButton(
                tooltip: 'Pick from the list',
                icon: const Icon(Icons.close),
                onPressed: _backToList,
              ),
      ),
      onChanged: _named,
    );
  }
}
