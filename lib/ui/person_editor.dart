import 'package:material_ui/material_ui.dart';

import '../core/state/people_index.dart';
import '../core/state/record_commands.dart';
import '../data/database/tempo_database.dart';
import 'theme/tempo_theme.dart';

/// Lets the People chips rename a Person everywhere and stop suggesting them.
class PersonEditor {
  final TempoDatabase database;
  final RecordCommands commands;

  /// Runs after a rename (and after its undo, the other way round), so the
  /// caller can bring what it already read in step.
  final Future<void> Function(String from, String to)? onRenamed;

  const PersonEditor({
    required this.database,
    required this.commands,
    this.onRenamed,
  });
}

enum PersonAction { rename, hide, show }

/// The press-and-hold menu under a Person's [chip].
Future<PersonAction?> showPersonMenu(
  BuildContext chip, {
  required bool isHidden,
}) {
  final box = chip.findRenderObject()! as RenderBox;
  final overlay =
      Navigator.of(chip).overlay!.context.findRenderObject()! as RenderBox;
  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  PopupMenuItem<PersonAction> item(PersonAction action, String label) =>
      PopupMenuItem(
        value: action,
        height: 48,
        child: Text(
          label,
          style: TempoText.body.copyWith(
            color: TempoColors.ink,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
  return showMenu<PersonAction>(
    context: chip,
    position: RelativeRect.fromRect(
      (topLeft & box.size).translate(0, box.size.height),
      Offset.zero & overlay.size,
    ),
    color: TempoColors.paper,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(TempoRadii.row),
      side: const BorderSide(color: TempoColors.ink, width: 2),
    ),
    items: [
      item(PersonAction.rename, 'Rename'),
      isHidden
          ? item(PersonAction.show, 'Show in suggestions')
          : item(PersonAction.hide, 'Hide'),
    ],
  );
}

/// [typed] as a Person's name, each word capitalised, or null when it would
/// not read back the same from a comment: it must be one or two words.
String? personName(String typed) {
  final name = typed
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .map((word) => word[0].toUpperCase() + word.substring(1))
      .join(' ');
  final read = peopleIn('w/ $name');
  return read.length == 1 && read.first == name ? name : null;
}

const String personNameError = 'One or two words, letters only';

/// "3 past entries", "1 past entry".
String pastEntries(int count) =>
    '$count past ${count == 1 ? 'entry' : 'entries'}';

/// Asks for [name]'s new name. As it is typed, says how many of [comments]
/// (every Record's that names someone) will change, and when the new name is
/// already someone's, that the two become one.
Future<String?> showRenamePersonDialog(
  BuildContext context, {
  required String name,
  required List<String> comments,
}) => showDialog<String>(
  context: context,
  builder: (_) => _RenamePersonDialog(name: name, comments: comments),
);

class _RenamePersonDialog extends StatefulWidget {
  final String name;
  final List<String> comments;

  const _RenamePersonDialog({required this.name, required this.comments});

  @override
  State<_RenamePersonDialog> createState() => _RenamePersonDialogState();
}

class _RenamePersonDialogState extends State<_RenamePersonDialog> {
  late final _controller = TextEditingController(
    text: widget.name,
  )..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);
  String? _error;

  late final String _key = widget.name.toLowerCase();

  /// The comments that name this Person, and everyone's entry count and
  /// latest spelling.
  late final List<String> _theirs = [];
  final Map<String, ({String name, int count})> _known = {};

  @override
  void initState() {
    super.initState();
    for (final comment in widget.comments) {
      for (final person in peopleIn(comment)) {
        final key = person.toLowerCase();
        _known[key] = (name: person, count: (_known[key]?.count ?? 0) + 1);
        if (key == _key) _theirs.add(comment);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Someone else who already has the typed name.
  ({String name, int count})? get _namesake {
    final key = personName(_controller.text)?.toLowerCase();
    return key == _key ? null : _known[key];
  }

  String get _effect {
    final to = personName(_controller.text);
    final changed = to == null || to == widget.name
        ? _theirs.length
        : _theirs.where((c) => renamePerson(c, widget.name, to) != c).length;
    final change = changed == 0
        ? 'No past entry names ${widget.name}, so only this note changes.'
        : 'Changes ${pastEntries(changed)}.';
    final namesake = _namesake;
    if (namesake == null) return change;
    return '$change ${namesake.name} is already in '
        '${pastEntries(namesake.count)}, so the two become one person.';
  }

  void _submit() {
    final name = personName(_controller.text);
    if (name == null) {
      setState(() => _error = personNameError);
      return;
    }
    Navigator.of(context).pop(name == widget.name ? null : name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Rename ${widget.name}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _submit(),
            cursorColor: TempoColors.ink,
            style: TempoText.body.copyWith(color: TempoColors.ink),
            decoration: InputDecoration(
              hintText: 'Name',
              hintStyle: TempoText.body.copyWith(color: TempoColors.inkFaint),
              errorText: _error,
            ),
          ),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _effect,
              style: TempoText.label.copyWith(
                color: TempoColors.inkMuted,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: TempoColors.ink),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: TempoColors.ink),
          onPressed: _submit,
          child: Text(_namesake == null ? 'Rename' : 'Merge'),
        ),
      ],
    );
  }
}
