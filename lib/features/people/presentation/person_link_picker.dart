import 'package:material_ui/material_ui.dart';

import '../../diary/domain/diary_record.dart';

class PersonLinkPicker extends StatelessWidget {
  const PersonLinkPicker({
    super.key,
    required this.text,
    required this.people,
    required this.linkedPersonIds,
    required this.onTogglePerson,
    required this.onAddPerson,
  });

  final String text;
  final List<Person> people;
  final List<String> linkedPersonIds;
  final ValueChanged<Person> onTogglePerson;
  final VoidCallback onAddPerson;

  @override
  Widget build(BuildContext context) {
    final linked = people
        .where((person) => linkedPersonIds.contains(person.id))
        .toList();
    final mentioned = people.where((person) {
      if (linkedPersonIds.contains(person.id)) return false;
      return [
        person.name,
        ...person.nicknames,
      ].any((name) => _containsName(text, name));
    }).toList();

    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (linked.isNotEmpty) ...[
            const Text(
              'Linked people',
              style: TextStyle(
                color: Color(0xFF7C8179),
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
            Wrap(
              spacing: 6,
              children: linked
                  .map(
                    (person) => InputChip(
                      label: Text(person.name),
                      onDeleted: () => onTogglePerson(person),
                      visualDensity: VisualDensity.compact,
                    ),
                  )
                  .toList(),
            ),
          ],
          if (mentioned.isNotEmpty) ...[
            const Text(
              'Possible matches in this entry — confirm before linking:',
              style: TextStyle(color: Color(0xFF7C8179), fontSize: 10),
            ),
            Wrap(
              spacing: 6,
              children: mentioned
                  .map(
                    (person) => ActionChip(
                      avatar: const Icon(Icons.link_rounded, size: 14),
                      label: Text(person.name),
                      onPressed: () => onTogglePerson(person),
                      visualDensity: VisualDensity.compact,
                    ),
                  )
                  .toList(),
            ),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onAddPerson,
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 15),
              label: const Text('Add a person'),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF536B55),
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(fontSize: 11),
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _containsName(String text, String name) {
    final value = name.trim();
    if (value.isEmpty) return false;
    return RegExp(
      '\\b${RegExp.escape(value)}\\b',
      caseSensitive: false,
    ).hasMatch(text);
  }
}
