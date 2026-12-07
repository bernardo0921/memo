import 'package:material_ui/material_ui.dart';

import '../../diary/domain/diary_record.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.aboutMe,
    required this.memories,
    required this.onAboutMeChanged,
    required this.onAddMemory,
    required this.onRemoveMemory,
  });

  final String aboutMe;
  final List<PersonalMemory> memories;
  final ValueChanged<String> onAboutMeChanged;
  final VoidCallback onAddMemory;
  final ValueChanged<PersonalMemory> onRemoveMemory;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  static const _ink = Color(0xFF252923);
  static const _muted = Color(0xFF7C8179);
  static const _line = Color(0xFFE8E9E2);
  static const _green = Color(0xFF536B55);
  late final TextEditingController _aboutController;

  @override
  void initState() {
    super.initState();
    _aboutController = TextEditingController(text: widget.aboutMe);
  }

  @override
  void didUpdateWidget(ProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.aboutMe != widget.aboutMe &&
        _aboutController.text != widget.aboutMe) {
      _aboutController.value = TextEditingValue(
        text: widget.aboutMe,
        selection: TextSelection.collapsed(offset: widget.aboutMe.length),
      );
    }
  }

  @override
  void dispose() {
    _aboutController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(36, 30, 36, 38),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'About me',
              style: TextStyle(
                color: _ink,
                fontSize: 24,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'A small, editable profile for stable facts and preferences. Memo uses it as personal context, not as a substitute for your journal.',
              style: TextStyle(color: _muted, fontSize: 12, height: 1.6),
            ),
            const SizedBox(height: 22),
            TextField(
              controller: _aboutController,
              onChanged: widget.onAboutMeChanged,
              minLines: 5,
              maxLines: 10,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: 'For example: I live in Bristol, prefer short summaries, and work as a designer.',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(13),
                  borderSide: const BorderSide(color: _line),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(13),
                  borderSide: const BorderSide(color: _line),
                ),
              ),
            ),
            const SizedBox(height: 28),
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Profile notes',
                        style: TextStyle(
                          color: _ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Your older saved memories are kept here.',
                        style: TextStyle(color: _muted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onAddMemory,
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add note'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _green,
                    side: const BorderSide(color: _line),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (widget.memories.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _line),
                ),
                child: const Text(
                  'No profile notes yet.',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              )
            else
              ...widget.memories.map(
                (memory) => Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 9),
                  padding: const EdgeInsets.fromLTRB(15, 13, 8, 13),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _line),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              memory.title,
                              style: const TextStyle(
                                color: _ink,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              memory.body,
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 12,
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove profile note',
                        onPressed: () => widget.onRemoveMemory(memory),
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 17,
                          color: _muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            const Row(
              children: [
                Icon(Icons.shield_outlined, size: 15, color: _muted),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Profile information is stored in your encrypted local diary.',
                    style: TextStyle(color: _muted, fontSize: 11),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class AddMemoryDialog extends StatefulWidget {
  const AddMemoryDialog({super.key});

  @override
  State<AddMemoryDialog> createState() => _AddMemoryDialogState();
}

class _AddMemoryDialogState extends State<AddMemoryDialog> {
  final _titleController = TextEditingController();
  final _bodyController = TextEditingController();

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  void _save() {
    final title = _titleController.text.trim();
    final body = _bodyController.text.trim();
    if (title.isEmpty || body.isEmpty) return;
    Navigator.of(context).pop(
      PersonalMemory(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: title,
        body: body,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a profile note'),
    content: SizedBox(
      width: 390,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _titleController,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'What is it?',
              hintText: 'e.g. My morning routine',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _bodyController,
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Add a few details',
              hintText: 'Write something you want to keep in mind...',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save note')),
    ],
  );
}
