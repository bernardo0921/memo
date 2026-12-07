import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/ai/ai_exceptions.dart';
import 'core/ai/local_ai_engine.dart';
import 'features/ai_assistant/domain/ai_assistant_service.dart';
import 'features/diary/data/diary_repository.dart';
import 'features/diary/domain/diary_record.dart';
import 'features/security/presentation/vault_gate.dart';

void main() {
  runApp(const MemoApp());
}

const _ink = Color(0xFF252923);
const _muted = Color(0xFF7C8179);
const _paper = Color(0xFFF8F8F4);
const _line = Color(0xFFE8E9E2);
const _green = Color(0xFF536B55);
const _paleGreen = Color(0xFFEAF0E8);

enum _VaultPhase { initializing, setup, locked, unlocked, error }

class MemoApp extends StatelessWidget {
  const MemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Memo — your private journal',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: _paper,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _green,
          surface: _paper,
          primary: _green,
        ),
        fontFamily: 'Segoe UI',
        textTheme: const TextTheme(
          headlineMedium: TextStyle(
            color: _ink,
            fontSize: 30,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.8,
          ),
          titleLarge: TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
          bodyMedium: TextStyle(color: _ink, fontSize: 14, height: 1.5),
        ),
      ),
      home: const MemoHome(),
    );
  }
}

class MemoHome extends StatefulWidget {
  const MemoHome({super.key});

  @override
  State<MemoHome> createState() => _MemoHomeState();
}

class _MemoHomeState extends State<MemoHome> with WidgetsBindingObserver {
  static const _idleLockDuration = Duration(minutes: 5);

  final _chatController = TextEditingController();
  final _chatFocusNode = FocusNode();
  final _searchController = TextEditingController();
  final _chatScrollController = ScrollController();
  final _repository = DiaryRepository();
  late final AiAssistantService _assistantService;
  final List<JournalNote> _notes = [];
  final List<PersonalMemory> _memories = [];
  final List<AssistantMessage> _messages = [];

  Timer? _saveTimer;
  Timer? _idleLockTimer;
  String _activePage = 'chat';
  String? _selectedNoteId;
  bool _contextVisible = true;
  bool _contextOpenedOnSmallScreen = false;
  bool _isLoaded = false;
  bool _isAnswering = false;
  String? _loadError;
  _VaultPhase _vaultPhase = _VaultPhase.initializing;
  DiaryVaultFileState _vaultFileState = DiaryVaultFileState.empty;
  DateTime? _lastActivity;
  int _sessionGeneration = 0;
  double _contextWidth = 308;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _assistantService = AiAssistantService(
      repository: _repository,
      engine: LocalAiEngine(),
    );
    _prepareVault();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idleLockTimer?.cancel();
    _saveTimer?.cancel();
    if (_repository.isUnlocked) {
      unawaited(_saveData().whenComplete(_repository.lock));
    } else {
      _repository.lock();
    }
    unawaited(_assistantService.dispose());
    _chatController.dispose();
    _chatFocusNode.dispose();
    _searchController.dispose();
    _chatScrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed ||
        _vaultPhase != _VaultPhase.unlocked) {
      return;
    }
    final lastActivity = _lastActivity;
    if (lastActivity != null &&
        DateTime.now().difference(lastActivity) >= _idleLockDuration) {
      _lockVault();
    } else {
      _scheduleIdleLock();
    }
  }

  Future<void> _prepareVault() async {
    try {
      final status = await _repository.inspectVault();
      if (!mounted) return;
      setState(() {
        _vaultFileState = status;
        _vaultPhase = status == DiaryVaultFileState.encrypted
            ? _VaultPhase.locked
            : _VaultPhase.setup;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error.toString();
        _isLoaded = true;
        _vaultPhase = _VaultPhase.error;
      });
    }
  }

  Future<void> _submitVaultPassword(String password) async {
    if (_vaultPhase == _VaultPhase.setup) {
      await _repository.createVault(password);
      if (!mounted) {
        _repository.lock();
        return;
      }
      setState(() {
        _vaultFileState = DiaryVaultFileState.encrypted;
        _vaultPhase = _VaultPhase.locked;
      });
    } else {
      await _repository.unlock(password);
    }
    try {
      final workspace = await _repository.loadWorkspace();
      if (!mounted) return;
      setState(() {
        _notes
          ..clear()
          ..addAll(workspace.notes);
        _memories
          ..clear()
          ..addAll(workspace.memories);
        _messages.clear();
        _isLoaded = true;
        _loadError = null;
        _vaultPhase = _VaultPhase.unlocked;
      });
      _recordActivity();
    } catch (_) {
      _repository.lock();
      rethrow;
    }
  }

  void _recordActivity() {
    if (_vaultPhase != _VaultPhase.unlocked) return;
    _lastActivity = DateTime.now();
    _scheduleIdleLock();
  }

  void _scheduleIdleLock() {
    _idleLockTimer?.cancel();
    final lastActivity = _lastActivity;
    if (lastActivity == null || _vaultPhase != _VaultPhase.unlocked) return;
    final remaining =
        _idleLockDuration - DateTime.now().difference(lastActivity);
    _idleLockTimer = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      _lockVault,
    );
  }

  Future<void> _lockVault() async {
    if (_vaultPhase != _VaultPhase.unlocked) return;
    _idleLockTimer?.cancel();
    try {
      await _flushData();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save before locking: $error')),
        );
      }
      _recordActivity();
      return;
    }
    if (_isAnswering) {
      try {
        _assistantService.cancel();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not cancel AI work: $error')),
          );
        }
      }
    }
    _sessionGeneration++;
    _repository.lock();
    _lastActivity = null;
    if (!mounted) return;
    setState(() {
      _notes.clear();
      _memories.clear();
      _messages.clear();
      _chatController.clear();
      _searchController.clear();
      _selectedNoteId = null;
      _isAnswering = false;
      _isLoaded = false;
      _vaultPhase = _VaultPhase.locked;
    });
  }

  Future<void> _loadData() async {
    if (mounted) {
      setState(() {
        _isLoaded = false;
        _loadError = null;
      });
    }
    try {
      final workspace = await _repository.loadWorkspace();
      if (!mounted) return;
      setState(() {
        _notes
          ..clear()
          ..addAll(workspace.notes);
        _memories
          ..clear()
          ..addAll(workspace.memories);
        _isLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error.toString();
        _isLoaded = true;
      });
    }
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 350), _saveData);
  }

  Future<void> _saveData() async {
    await _repository.saveWorkspace(notes: _notes, memories: _memories);
  }

  Future<void> _flushData() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    await _saveData();
  }

  String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

  void _createNote() {
    final now = DateTime.now();
    final note = JournalNote(
      id: _newId(),
      title: '',
      body: '',
      occasionDate: now,
      recordedAt: now,
      updatedAt: now,
    );
    setState(() {
      _notes.insert(0, note);
      _selectedNoteId = note.id;
      _activePage = 'journal';
    });
    _scheduleSave();
  }

  void _deleteNote(JournalNote note) {
    setState(() {
      _notes.remove(note);
      if (_selectedNoteId == note.id) {
        _selectedNoteId = _notes.isEmpty ? null : _notes.first.id;
      }
    });
    _scheduleSave();
  }

  void _updateNote(
    JournalNote note, {
    String? title,
    String? body,
    DateTime? occasionDate,
    DateTime? recordedAt,
  }) {
    setState(() {
      if (title != null) note.title = title;
      if (body != null) note.body = body;
      if (occasionDate != null) note.occasionDate = occasionDate;
      if (recordedAt != null) note.recordedAt = recordedAt;
      note.updatedAt = DateTime.now();
    });
    _scheduleSave();
  }

  Future<void> _selectNoteDate(
    JournalNote note,
    DiaryDateBasis dateBasis,
  ) async {
    final currentDate =
        (dateBasis == DiaryDateBasis.occasion
            ? note.occasionDate
            : note.recordedAt) ??
        note.recordedAt;
    final date = await showDatePicker(
      context: context,
      initialDate: currentDate,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
      helpText: dateBasis == DiaryDateBasis.occasion
          ? 'When did this happen?'
          : 'When did you record this entry?',
    );
    if (date == null || !mounted) return;
    final selectedDate = DateTime(date.year, date.month, date.day);
    if (dateBasis == DiaryDateBasis.occasion) {
      _updateNote(note, occasionDate: selectedDate);
    } else {
      _updateNote(note, recordedAt: selectedDate);
    }
  }

  Future<void> _addMemory() async {
    final result = await showDialog<PersonalMemory>(
      context: context,
      builder: (context) => const AddMemoryDialog(),
    );
    if (result == null || !mounted) return;
    setState(() => _memories.insert(0, result));
    _scheduleSave();
  }

  Future<void> _sendMessage([String? suggestion]) async {
    final text = (suggestion ?? _chatController.text).trim();
    if (text.isEmpty || _isAnswering) return;
    final sessionGeneration = _sessionGeneration;
    final conversation = List<AssistantMessage>.of(_messages);
    setState(() {
      _messages.add(AssistantMessage(text: text, fromUser: true));
      _chatController.clear();
      _isAnswering = true;
    });
    try {
      await _flushData();
      final reply = await _assistantService.ask(
        question: text,
        conversation: conversation,
      );
      if (!mounted || sessionGeneration != _sessionGeneration) return;
      setState(() {
        _messages.add(
          AssistantMessage(
            text: reply.text,
            fromUser: false,
            sources: reply.sources,
          ),
        );
      });
    } on AiCancelledException {
      if (!mounted || sessionGeneration != _sessionGeneration) return;
      setState(() {
        _messages.add(
          const AssistantMessage(text: 'Response cancelled.', fromUser: false),
        );
      });
    } catch (error) {
      if (!mounted || sessionGeneration != _sessionGeneration) return;
      setState(() {
        _messages.add(
          AssistantMessage(
            text: 'I could not complete the local AI request: $error',
            fromUser: false,
            isError: true,
          ),
        );
      });
    } finally {
      if (mounted && sessionGeneration == _sessionGeneration) {
        setState(() => _isAnswering = false);
      }
    }
    if (!mounted || sessionGeneration != _sessionGeneration) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScrollController.hasClients) {
        _chatScrollController.animateTo(
          _chatScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_vaultPhase == _VaultPhase.initializing) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: _green)),
      );
    }
    if (_vaultPhase == _VaultPhase.setup || _vaultPhase == _VaultPhase.locked) {
      return VaultGate(
        isSetup: _vaultPhase == _VaultPhase.setup,
        migratingExistingData:
            _vaultFileState == DiaryVaultFileState.legacyPlaintext,
        onSubmit: _submitVaultPassword,
      );
    }
    if (!_isLoaded) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: _green)),
      );
    }
    if (_loadError != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: _green,
                  size: 32,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Your local journal could not be opened.',
                  style: TextStyle(
                    color: _ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _loadError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _muted, fontSize: 12),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _vaultPhase == _VaultPhase.error
                      ? _prepareVault
                      : _loadData,
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Listener(
      onPointerDown: (_) => _recordActivity(),
      onPointerMove: (_) => _recordActivity(),
      onPointerSignal: (_) => _recordActivity(),
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent) _recordActivity();
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          body: LayoutBuilder(
            builder: (context, constraints) {
              final compactLayout = constraints.maxWidth < 980;
              final showContext = _contextVisible && !compactLayout;
              final showSmallContext =
                  compactLayout && _contextOpenedOnSmallScreen;
              return Row(
                children: [
                  _buildNavigation(constraints.maxWidth),
                  Expanded(
                    child: showSmallContext
                        ? _buildContextPanel()
                        : Column(
                            children: [
                              _buildTopBar(showContext, compactLayout),
                              Expanded(
                                child: _activePage == 'chat'
                                    ? _buildChat()
                                    : _buildJournal(),
                              ),
                            ],
                          ),
                  ),
                  if (showContext) ...[
                    GestureDetector(
                      onHorizontalDragUpdate: (details) {
                        setState(() {
                          _contextWidth = (_contextWidth - details.delta.dx)
                              .clamp(260, 440);
                        });
                      },
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeColumn,
                        child: Container(width: 8, color: _paper),
                      ),
                    ),
                    SizedBox(width: _contextWidth, child: _buildContextPanel()),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildNavigation(double width) {
    final compact = width < 720;
    final navWidth = compact ? 76.0 : 224.0;
    return Container(
      width: navWidth,
      decoration: const BoxDecoration(
        color: Color(0xFFF1F2EC),
        border: Border(right: BorderSide(color: _line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 16 : 24, 25, 16, 30),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: _green,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    Icons.auto_awesome_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 11),
                  const Text(
                    'memo',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.7,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!compact)
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 0, 10),
              child: Text(
                'WORKSPACE',
                style: TextStyle(
                  color: _muted,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
            ),
          _navItem(
            icon: Icons.chat_bubble_outline_rounded,
            label: 'AI chat',
            selected: _activePage == 'chat',
            compact: compact,
            onTap: () => setState(() => _activePage = 'chat'),
          ),
          _navItem(
            icon: Icons.menu_book_rounded,
            label: 'Journal',
            selected: _activePage == 'journal',
            compact: compact,
            onTap: () => setState(() => _activePage = 'journal'),
          ),
          if (!compact) ...[
            const SizedBox(height: 27),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 14, 11),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'YOUR SPACE',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'New journal entry',
                    onPressed: _createNote,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            if (_notes.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 2, 20, 8),
                child: Text(
                  'Your entries will appear here.',
                  style: TextStyle(color: _muted, fontSize: 12, height: 1.5),
                ),
              )
            else
              ..._notes.take(5).map((note) => _recentNoteItem(note)),
          ],
          const Spacer(),
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 12 : 20, 12, 12, 20),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 17,
                  backgroundColor: Color(0xFFDCE4D8),
                  child: Icon(Icons.person_outline_rounded, color: _green),
                ),
                if (!compact) ...[
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Your private space',
                          style: TextStyle(
                            color: _ink,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'Stored on this device',
                          style: TextStyle(color: _muted, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem({
    required IconData icon,
    required String label,
    required bool selected,
    required bool compact,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 3),
      child: Tooltip(
        message: compact ? label : '',
        child: Material(
          color: selected ? _paleGreen : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: SizedBox(
              height: 42,
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (!compact) const SizedBox(width: 12),
                  Icon(icon, size: 18, color: selected ? _green : _muted),
                  if (!compact) ...[
                    const SizedBox(width: 12),
                    Text(
                      label,
                      style: TextStyle(
                        color: selected ? _green : _ink,
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _recentNoteItem(JournalNote note) {
    final title = note.title.trim().isEmpty ? 'Untitled entry' : note.title;
    return InkWell(
      onTap: () => setState(() {
        _selectedNoteId = note.id;
        _activePage = 'journal';
      }),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(26, 9, 18, 9),
        child: Row(
          children: [
            const Icon(Icons.description_outlined, size: 15, color: _muted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _ink, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(bool showContext, bool compactLayout) {
    return Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: const BoxDecoration(
        color: _paper,
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: Row(
        children: [
          Text(
            _activePage == 'chat' ? 'A little space for you' : 'Your journal',
            style: const TextStyle(
              color: _ink,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFF0F1EC),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                if (_isAnswering)
                  const SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: _green,
                    ),
                  )
                else
                  const Icon(Icons.circle, size: 7, color: _green),
                const SizedBox(width: 7),
                Text(
                  _isAnswering ? 'Working locally' : 'On-device AI · no cloud',
                  style: const TextStyle(color: _muted, fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (_activePage == 'chat' && (_messages.isNotEmpty || _isAnswering))
            IconButton(
              tooltip: _isAnswering ? 'Cancel response' : 'Clear conversation',
              onPressed: _isAnswering
                  ? _cancelResponse
                  : () => setState(_messages.clear),
              icon: Icon(
                _isAnswering
                    ? Icons.stop_circle_outlined
                    : Icons.delete_sweep_outlined,
                size: 19,
                color: _isAnswering ? _green : _muted,
              ),
            ),
          IconButton(
            tooltip: 'Lock journal now',
            onPressed: _lockVault,
            icon: const Icon(Icons.lock_outline_rounded, size: 19),
            color: _muted,
          ),
          IconButton(
            tooltip: showContext || _contextOpenedOnSmallScreen
                ? 'Hide personal context'
                : 'Show personal context',
            onPressed: () => setState(() {
              if (compactLayout) {
                _contextOpenedOnSmallScreen = !_contextOpenedOnSmallScreen;
              } else {
                _contextVisible = !_contextVisible;
              }
            }),
            icon: Icon(
              Icons.view_sidebar_outlined,
              size: 19,
              color: showContext || _contextOpenedOnSmallScreen
                  ? _green
                  : _muted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChat() {
    return Column(
      children: [
        Expanded(
          child: _messages.isEmpty
              ? _buildChatWelcome()
              : ListView.builder(
                  controller: _chatScrollController,
                  padding: const EdgeInsets.fromLTRB(38, 35, 38, 22),
                  itemCount: _messages.length + (_isAnswering ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == _messages.length) {
                      return _buildThinkingIndicator();
                    }
                    final message = _messages[index];
                    return _chatBubble(message);
                  },
                ),
        ),
        _buildComposer(),
      ],
    );
  }

  Widget _buildThinkingIndicator() {
    return const Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 1.7, color: _green),
            ),
            SizedBox(width: 10),
            Text(
              'Searching your journal and thinking locally…',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChatWelcome() {
    final date = DateTime.now();
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final dateLabel =
        '${weekdays[date.weekday - 1]}, ${months[date.month - 1]} ${date.day}';

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 30, 32, 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dateLabel.toUpperCase(),
                style: const TextStyle(
                  color: _muted,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Today, in your words.',
                style: TextStyle(
                  color: _ink,
                  fontSize: 34,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -1.1,
                ),
              ),
              const SizedBox(height: 9),
              const Text(
                'A quiet place to untangle a thought, capture a moment, or simply begin.',
                style: TextStyle(color: _muted, fontSize: 14, height: 1.6),
              ),
              const SizedBox(height: 36),
              const Text(
                'A few ways to get started',
                style: TextStyle(
                  color: _ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 13),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _promptCard(
                    icon: Icons.wb_sunny_outlined,
                    title: 'Check in with yourself',
                    prompt: 'What’s been on my mind today?',
                  ),
                  _promptCard(
                    icon: Icons.spa_outlined,
                    title: 'Notice a small win',
                    prompt: 'What’s one thing that went well today?',
                  ),
                  _promptCard(
                    icon: Icons.edit_note_rounded,
                    title: 'Start a journal entry',
                    prompt: 'Help me get started with today’s journal.',
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  const Icon(
                    Icons.lock_outline_rounded,
                    size: 14,
                    color: _muted,
                  ),
                  const SizedBox(width: 7),
                  const Text(
                    'Your writing stays on this device.',
                    style: TextStyle(color: _muted, fontSize: 11),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _promptCard({
    required IconData icon,
    required String title,
    required String prompt,
  }) {
    return SizedBox(
      width: 198,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            _chatController.text = prompt;
            _chatController.selection = TextSelection.collapsed(
              offset: _chatController.text.length,
            );
            _chatFocusNode.requestFocus();
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 92),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 18, color: _green),
                const SizedBox(height: 13),
                Text(
                  title,
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  prompt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 10,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chatBubble(AssistantMessage message) {
    return Align(
      alignment: message.fromUser
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 580),
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 13),
        decoration: BoxDecoration(
          color: message.fromUser
              ? _green
              : message.isError
              ? const Color(0xFFFFF1EF)
              : Colors.white,
          borderRadius: BorderRadius.circular(15),
          border: message.fromUser
              ? null
              : Border.all(
                  color: message.isError ? const Color(0xFFE7C7C2) : _line,
                ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              message.text,
              style: TextStyle(
                color: message.fromUser
                    ? Colors.white
                    : message.isError
                    ? const Color(0xFF8F3F35)
                    : _ink,
                fontSize: 13,
                height: 1.55,
              ),
            ),
            if (message.sources.isNotEmpty && !message.fromUser) ...[
              const SizedBox(height: 12),
              const Divider(height: 1, color: _line),
              const SizedBox(height: 8),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: message.sources.map((source) {
                  final date = source.type == DiaryRecordType.memory
                      ? 'Memory'
                      : 'Occasion ${source.occasionDate == null ? 'unknown' : _formatDate(source.occasionDate!)} · '
                            'recorded ${_formatDate(source.recordedAt!)}';
                  return ActionChip(
                    avatar: const Icon(
                      Icons.open_in_new_rounded,
                      color: _green,
                      size: 13,
                    ),
                    label: Text('${source.title} · $date'),
                    onPressed: () => _openSource(source),
                    visualDensity: VisualDensity.compact,
                    backgroundColor: _paleGreen,
                    side: BorderSide.none,
                    labelStyle: const TextStyle(color: _green, fontSize: 10),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _openSource(DiarySource source) {
    setState(() {
      if (source.type == DiaryRecordType.entry) {
        _selectedNoteId = source.id;
        _activePage = 'journal';
      } else {
        _contextVisible = true;
        if (MediaQuery.sizeOf(context).width < 980) {
          _contextOpenedOnSmallScreen = true;
        }
      }
    });
  }

  void _cancelResponse() {
    try {
      _assistantService.cancel();
    } catch (error) {
      setState(() {
        _messages.add(
          AssistantMessage(
            text: 'I could not cancel the local request: $error',
            fromUser: false,
            isError: true,
          ),
        );
      });
    }
  }

  Widget _buildComposer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 23),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(17, 7, 8, 7),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: const Color(0xFFDCDDD5)),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x08000000),
                      blurRadius: 16,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _chatController,
                        focusNode: _chatFocusNode,
                        readOnly: _isAnswering,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        onSubmitted: (_) => _sendMessage(),
                        decoration: const InputDecoration(
                          hintText:
                              'Write a thought, or ask yourself a question...',
                          hintStyle: TextStyle(color: _muted, fontSize: 13),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(vertical: 11),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'Send message',
                      onPressed: _isAnswering ? null : _sendMessage,
                      style: IconButton.styleFrom(
                        backgroundColor: _green,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 9),
              Text(
                _isAnswering ? 'Your model runs entirely on this device.' : 'Private, on-device answers. Your notes are never sent to a service.',
                style: const TextStyle(color: _muted, fontSize: 10),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildJournal() {
    final selectedNote = _notes
        .where((note) => note.id == _selectedNoteId)
        .firstOrNull;
    final filteredNotes = _notes.where((note) {
      final query = _searchController.text.trim().toLowerCase();
      return query.isEmpty ||
          note.title.toLowerCase().contains(query) ||
          note.body.toLowerCase().contains(query);
    }).toList();
    return Row(
      children: [
        SizedBox(
          width: 250,
          child: Container(
            decoration: const BoxDecoration(
              border: Border(right: BorderSide(color: _line)),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(17, 18, 13, 12),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Entries',
                          style: TextStyle(
                            color: _ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'New journal entry',
                        onPressed: _createNote,
                        icon: const Icon(Icons.add_rounded, size: 19),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  child: SizedBox(
                    height: 36,
                    child: TextField(
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontSize: 12),
                      decoration: InputDecoration(
                        hintText: 'Search entries',
                        hintStyle: const TextStyle(color: _muted, fontSize: 12),
                        prefixIcon: const Icon(Icons.search_rounded, size: 17),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 34,
                        ),
                        contentPadding: EdgeInsets.zero,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9),
                          borderSide: const BorderSide(color: _line),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9),
                          borderSide: const BorderSide(color: _line),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: filteredNotes.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(22),
                            child: Text(
                              _notes.isEmpty
                                  ? 'Your journal is ready when you are.'
                                  : 'No entries match your search.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 12,
                                height: 1.5,
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          itemCount: filteredNotes.length,
                          itemBuilder: (context, index) {
                            final note = filteredNotes[index];
                            final active = selectedNote?.id == note.id;
                            return Material(
                              color: active ? _paleGreen : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () =>
                                    setState(() => _selectedNoteId = note.id),
                                child: Padding(
                                  padding: const EdgeInsets.all(11),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        note.title.trim().isEmpty
                                            ? 'Untitled entry'
                                            : note.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: _ink,
                                          fontSize: 12,
                                          fontWeight: active
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        note.body.trim().isEmpty
                                            ? 'No additional text'
                                            : note.body.replaceAll('\n', ' '),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: _muted,
                                          fontSize: 10,
                                          height: 1.4,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        _formatDate(note.updatedAt),
                                        style: const TextStyle(
                                          color: _muted,
                                          fontSize: 9,
                                        ),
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
            ),
          ),
        ),
        Expanded(
          child: selectedNote == null
              ? _buildJournalEmpty()
              : _buildNoteEditor(selectedNote),
        ),
      ],
    );
  }

  Widget _buildJournalEmpty() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: _paleGreen,
              borderRadius: BorderRadius.circular(17),
            ),
            child: const Icon(Icons.edit_note_rounded, color: _green, size: 27),
          ),
          const SizedBox(height: 17),
          const Text(
            'Make room for a thought.',
            style: TextStyle(
              color: _ink,
              fontSize: 19,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 7),
          const Text(
            'Your entries are private and saved on this device.',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _createNote,
            icon: const Icon(Icons.add_rounded, size: 17),
            label: const Text('Write an entry'),
            style: FilledButton.styleFrom(
              backgroundColor: _green,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoteEditor(JournalNote note) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 15, 20, 10),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _dateControl(
                      'Occasion',
                      note.occasionDate,
                      Icons.event_outlined,
                      () => _selectNoteDate(note, DiaryDateBasis.occasion),
                    ),
                    _dateControl(
                      'Recorded',
                      note.recordedAt,
                      Icons.edit_calendar_outlined,
                      () => _selectNoteDate(note, DiaryDateBasis.recorded),
                    ),
                    Text(
                      'Edited ${_formatDate(note.updatedAt)}',
                      style: const TextStyle(color: _muted, fontSize: 10),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Delete entry',
                onPressed: () => _deleteNote(note),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                color: _muted,
              ),
            ],
          ),
        ),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(38, 12, 38, 30),
                child: Column(
                  children: [
                    TextFormField(
                      key: ValueKey('note-title-${note.id}'),
                      initialValue: note.title,
                      onChanged: (value) => _updateNote(note, title: value),
                      style: const TextStyle(
                        color: _ink,
                        fontSize: 27,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.6,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Give this entry a title',
                        hintStyle: TextStyle(color: Color(0xFFB3B7AE)),
                        border: InputBorder.none,
                      ),
                    ),
                    const SizedBox(height: 7),
                    const Divider(color: _line, height: 1),
                    const SizedBox(height: 14),
                    Expanded(
                      child: TextFormField(
                        key: ValueKey('note-body-${note.id}'),
                        initialValue: note.body,
                        onChanged: (value) => _updateNote(note, body: value),
                        expands: true,
                        minLines: null,
                        maxLines: null,
                        textAlignVertical: TextAlignVertical.top,
                        style: const TextStyle(
                          color: _ink,
                          fontSize: 14,
                          height: 1.8,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Start anywhere. What happened today? What would you like to remember?',
                          hintStyle: TextStyle(color: Color(0xFFB3B7AE)),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _dateControl(
    String label,
    DateTime? date,
    IconData icon,
    VoidCallback onPressed,
  ) => TextButton.icon(
    onPressed: onPressed,
    icon: Icon(icon, size: 15),
    label: Text('$label · ${date == null ? 'Set date' : _formatDate(date)}'),
    style: TextButton.styleFrom(
      foregroundColor: _green,
      textStyle: const TextStyle(fontSize: 11),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
  );

  Widget _buildContextPanel() {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFFBFBF8),
        border: Border(left: BorderSide(color: _line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 23, 16, 14),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your context',
                        style: TextStyle(
                          color: _ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Things you want to remember',
                        style: TextStyle(color: _muted, fontSize: 10),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close personal context',
                  onPressed: () => setState(() {
                    _contextVisible = false;
                    _contextOpenedOnSmallScreen = false;
                  }),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  tooltip: 'Add a memory',
                  onPressed: _addMemory,
                  icon: const Icon(Icons.add_rounded, size: 19),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: _line),
          Expanded(
            child: _memories.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: _paleGreen,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: const Icon(
                            Icons.bookmark_border_rounded,
                            size: 20,
                            color: _green,
                          ),
                        ),
                        const SizedBox(height: 17),
                        const Text(
                          'A little about you',
                          style: TextStyle(
                            color: _ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 7),
                        const Text(
                          'Keep the details that matter close at hand. Add routines, people, goals, or anything you want to remember.',
                          style: TextStyle(
                            color: _muted,
                            fontSize: 11,
                            height: 1.6,
                          ),
                        ),
                        const SizedBox(height: 17),
                        OutlinedButton.icon(
                          onPressed: _addMemory,
                          icon: const Icon(Icons.add_rounded, size: 16),
                          label: const Text('Add a memory'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _green,
                            side: const BorderSide(color: _line),
                            textStyle: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _memories.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final memory = _memories[index];
                      return Container(
                        padding: const EdgeInsets.fromLTRB(13, 12, 7, 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(11),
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
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    memory.body,
                                    style: const TextStyle(
                                      color: _muted,
                                      fontSize: 11,
                                      height: 1.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Remove memory',
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                setState(() => _memories.removeAt(index));
                                _scheduleSave();
                              },
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: _muted,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 13, 18, 15),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: _line)),
            ),
            child: const Row(
              children: [
                Icon(Icons.shield_outlined, size: 14, color: _muted),
                SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Your personal context stays on this device.',
                    style: TextStyle(color: _muted, fontSize: 10, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }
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
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      title: const Text(
        'Add to your context',
        style: TextStyle(color: _ink, fontSize: 18),
      ),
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
        FilledButton(
          onPressed: _save,
          style: FilledButton.styleFrom(
            backgroundColor: _green,
            foregroundColor: Colors.white,
          ),
          child: const Text('Save memory'),
        ),
      ],
    );
  }
}
