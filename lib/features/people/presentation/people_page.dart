import 'package:material_ui/material_ui.dart';

import '../../diary/domain/diary_record.dart';
import 'person_editor_dialog.dart';

class PeoplePage extends StatefulWidget {
  const PeoplePage({
    super.key,
    required this.people,
    required this.selectedPersonId,
    required this.onSavePerson,
  });

  final List<Person> people;
  final String? selectedPersonId;
  final ValueChanged<Person> onSavePerson;

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  static const _ink = Color(0xFF252923);
  static const _muted = Color(0xFF7C8179);
  static const _green = Color(0xFF536B55);
  static const _line = Color(0xFFE8E9E2);
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final people =
        widget.people.where((person) {
          final query = _query.toLowerCase();
          return query.isEmpty ||
              person.name.toLowerCase().contains(query) ||
              person.nicknames.any(
                (value) => value.toLowerCase().contains(query),
              ) ||
              person.emails.any((value) => value.toLowerCase().contains(query));
        }).toList()..sort(
          (left, right) =>
              left.name.toLowerCase().compareTo(right.name.toLowerCase()),
        );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 24, 32, 18),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'People',
                      style: TextStyle(
                        color: _ink,
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 5),
                    Text(
                      'Names, nicknames, emails, and details you want your assistant to remember.',
                      style: TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: () => _editPerson(context),
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                label: const Text('Add person'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 32, 18),
          child: TextField(
            onChanged: (value) => setState(() => _query = value.trim()),
            decoration: InputDecoration(
              hintText: 'Search people',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _line),
              ),
            ),
          ),
        ),
        Expanded(
          child: people.isEmpty
              ? Center(
                  child: Text(
                    widget.people.isEmpty
                        ? 'Add someone you want Memo to recognize.'
                        : 'No people match your search.',
                    style: const TextStyle(color: _muted, fontSize: 13),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(32, 0, 32, 28),
                  itemCount: people.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final person = people[index];
                    final selected = person.id == widget.selectedPersonId;
                    return Material(
                      color: selected ? const Color(0xFFEAF0E8) : Colors.white,
                      borderRadius: BorderRadius.circular(13),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(13),
                        onTap: () => _editPerson(context, person),
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(color: _line),
                          ),
                          child: Row(
                            children: [
                              const CircleAvatar(
                                backgroundColor: Color(0xFFEAF0E8),
                                child: Icon(
                                  Icons.person_outline_rounded,
                                  color: _green,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      person.name,
                                      style: const TextStyle(
                                        color: _ink,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (person.nicknames.isNotEmpty)
                                      Text(
                                        'Also known as ${person.nicknames.join(', ')}',
                                        style: const TextStyle(
                                          color: _muted,
                                          fontSize: 11,
                                        ),
                                      ),
                                    if (person.emails.isNotEmpty)
                                      Text(
                                        person.emails.join(' · '),
                                        style: const TextStyle(
                                          color: _muted,
                                          fontSize: 11,
                                        ),
                                      ),
                                    if (person.details.isNotEmpty) ...[
                                      const SizedBox(height: 5),
                                      Text(
                                        person.details,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: _ink,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const Icon(
                                Icons.edit_outlined,
                                color: _muted,
                                size: 18,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _editPerson(BuildContext context, [Person? person]) async {
    final result = await PersonEditorDialog.show(context, person: person);
    if (result != null) widget.onSavePerson(result);
  }
}
