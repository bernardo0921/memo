import 'package:material_ui/material_ui.dart';

import '../../diary/domain/diary_record.dart';

class PersonEditorDialog extends StatefulWidget {
  const PersonEditorDialog({super.key, this.person});

  final Person? person;

  static Future<Person?> show(BuildContext context, {Person? person}) =>
      showDialog<Person>(
        context: context,
        builder: (context) => PersonEditorDialog(person: person),
      );

  @override
  State<PersonEditorDialog> createState() => _PersonEditorDialogState();
}

class _PersonEditorDialogState extends State<PersonEditorDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _nicknamesController;
  late final TextEditingController _emailsController;
  late final TextEditingController _detailsController;

  @override
  void initState() {
    super.initState();
    final person = widget.person;
    _nameController = TextEditingController(text: person?.name ?? '');
    _nicknamesController = TextEditingController(
      text: person?.nicknames.join(', ') ?? '',
    );
    _emailsController = TextEditingController(
      text: person?.emails.join(', ') ?? '',
    );
    _detailsController = TextEditingController(text: person?.details ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nicknamesController.dispose();
    _emailsController.dispose();
    _detailsController.dispose();
    super.dispose();
  }

  List<String> _splitValues(String value) => value
      .split(RegExp(r'[,;\n]'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toSet()
      .toList();

  void _save() {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;
    final existing = widget.person;
    Navigator.of(context).pop(
      Person(
        id: existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name: name,
        nicknames: _splitValues(_nicknamesController.text),
        emails: _splitValues(_emailsController.text),
        details: _detailsController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.person == null ? 'Add a person' : 'Edit person'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameController,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'e.g. Alex Morgan',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nicknamesController,
              decoration: const InputDecoration(
                labelText: 'Nicknames',
                hintText: 'Separate with commas',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _emailsController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email addresses',
                hintText: 'Separate with commas',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _detailsController,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Details',
                hintText: 'Relationship, preferences, or useful facts',
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save person')),
    ],
  );
}
