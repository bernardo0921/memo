import 'package:material_ui/material_ui.dart';

class ThreadNameDialog extends StatefulWidget {
  const ThreadNameDialog({super.key, required this.initialName});

  final String initialName;

  static Future<String?> show(BuildContext context, String currentName) =>
      showDialog<String>(
        context: context,
        builder: (context) => ThreadNameDialog(initialName: currentName),
      );

  @override
  State<ThreadNameDialog> createState() => _ThreadNameDialogState();
}

class _ThreadNameDialogState extends State<ThreadNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Name this conversation'),
    content: SizedBox(
      width: 360,
      child: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        decoration: const InputDecoration(labelText: 'Conversation name'),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
        child: const Text('Save name'),
      ),
    ],
  );
}
