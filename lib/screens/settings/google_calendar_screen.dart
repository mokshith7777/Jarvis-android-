import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/google_calendar_service.dart';
import '../../services/settings_service.dart';

class GoogleCalendarScreen extends StatefulWidget {
  const GoogleCalendarScreen({super.key});

  @override
  State<GoogleCalendarScreen> createState() => _GoogleCalendarScreenState();
}

class _GoogleCalendarScreenState extends State<GoogleCalendarScreen> {
  final GoogleCalendarService _calendar = GoogleCalendarService.instance;
  bool _initializing = true;
  String _eventFilter = 'All';
  String? _initializationError;

  @override
  void initState() {
    super.initState();
    _calendar.addListener(_onChanged);
    _initialize();
  }

  @override
  void dispose() {
    _calendar.removeListener(_onChanged);
    super.dispose();
  }

  Future<void> _initialize() async {
    setState(() {
      _initializing = true;
      _initializationError = null;
    });
    try {
      await _calendar.initialize();
    } catch (error) {
      _initializationError = error.toString().replaceFirst('Exception: ', '');
    } finally {
      if (mounted) setState(() => _initializing = false);
    }
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Exception: ', '')),
          ),
        );
    }
  }

  Future<void> _createEvent() async {
    final titleController = TextEditingController();
    final descriptionController = TextEditingController();
    final now = DateTime.now();
    DateTime start = now.add(const Duration(hours: 1));

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('New calendar event'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(labelText: 'Event title'),
                  textCapitalization: TextCapitalization.sentences,
                ),
                TextField(
                  controller: descriptionController,
                  decoration: const InputDecoration(
                    labelText: 'Description (optional)',
                  ),
                  maxLines: 2,
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Starts'),
                  subtitle: Text(DateFormat.yMMMd().add_jm().format(start)),
                  trailing: const Icon(Icons.edit_calendar_rounded),
                  onTap: () async {
                    final date = await showDatePicker(
                      context: dialogContext,
                      initialDate: start,
                      firstDate: DateTime.now().subtract(
                        const Duration(days: 1),
                      ),
                      lastDate: DateTime.now().add(
                        const Duration(days: 365),
                      ),
                    );
                    if (date == null || !dialogContext.mounted) return;
                    final time = await showTimePicker(
                      context: dialogContext,
                      initialTime: TimeOfDay.fromDateTime(start),
                    );
                    if (time == null || !dialogContext.mounted) return;
                    setDialogState(() {
                      start = DateTime(
                        date.year,
                        date.month,
                        date.day,
                        time.hour,
                        time.minute,
                      );
                    });
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );

    final title = titleController.text.trim();
    final description = descriptionController.text.trim();
    titleController.dispose();
    descriptionController.dispose();

    if (result != true || title.isEmpty || !mounted) return;
    await _run(
      () => _calendar.createEvent(
        title: title,
        description: description,
        start: start,
        end: start.add(const Duration(hours: 1)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = _calendar.user;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Google Calendar'),
        actions: [
          if (_calendar.hasCalendarAccess && user != null)
            IconButton(
              tooltip: 'Refresh events',
              onPressed: _calendar.isBusy
                  ? null
                  : () => _run(_calendar.refreshEvents),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: _initializing || _calendar.isBusy
            ? const Center(child: CircularProgressIndicator())
            : _initializationError != null
                ? _initializationErrorView()
                : user == null
                    ? _connectView()
                    : !_calendar.hasCalendarAccess
                        ? _calendarAccessView(user.email)
                        : _eventList(),
      ),
      floatingActionButton: user != null && _calendar.hasCalendarAccess
          ? FloatingActionButton.extended(
              onPressed: _calendar.isBusy ? null : _createEvent,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Create event'),
            )
          : null,
    );
  }

  Widget _initializationErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, size: 52),
            const SizedBox(height: 12),
            const Text(
              'Calendar integration could not initialize',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(_initializationError!, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _initialize,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _connectView() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.calendar_month_rounded, size: 64),
            const SizedBox(height: 16),
            const Text(
              'Connect your Google account',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              'Sign in to Firebase with Google. Calendar access is a separate optional permission and will not be requested until you enable it.',
              textAlign: TextAlign.center,
            ),
            if (_calendar.error != null) ...[
              const SizedBox(height: 12),
              Text(
                _calendar.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => _run(_calendar.connect),
              icon: const Icon(Icons.login_rounded),
              label: const Text('Sign in with Google'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _calendarAccessView(String? email) {
    final needsAccountReconnect = !_calendar.hasGoogleAccount;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.event_available_rounded, size: 64),
            const SizedBox(height: 16),
            const Text(
              'Calendar access is not enabled',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            if (email != null && email.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(email, textAlign: TextAlign.center),
            ],
            const SizedBox(height: 8),
            Text(
              needsAccountReconnect
                  ? 'Reconnect your Google account to continue. This is required after an app restart because Calendar access tokens are not stored by JARVIS.'
                  : 'Firebase sign-in is active. Enable the separate Google Calendar permission to read and create events.',
              textAlign: TextAlign.center,
            ),
            if (_calendar.error != null) ...[
              const SizedBox(height: 12),
              Text(
                _calendar.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => _run(
                needsAccountReconnect
                    ? _calendar.connect
                    : _calendar.authorizeCalendar,
              ),
              icon: Icon(
                needsAccountReconnect
                    ? Icons.login_rounded
                    : Icons.verified_user_outlined,
              ),
              label: Text(
                needsAccountReconnect
                    ? 'Reconnect Google account'
                    : 'Enable Calendar access',
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _calendar.isBusy
                  ? null
                  : () => _run(_calendar.disconnect),
              child: const Text('Disconnect Firebase account'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _eventList() {
    final allEvents = _calendar.events;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    DateTime? eventDate(Map<String, dynamic> event) {
      final start = event['start'] as Map<String, dynamic>? ?? {};
      final allDay = start['date']?.toString();
      if (allDay != null) {
        final parts = allDay.split('-');
        if (parts.length == 3) {
          return DateTime.tryParse('${parts[0]}-${parts[1]}-${parts[2]}T00:00:00');
        }
      }
      final raw = start['dateTime']?.toString();
      return raw == null ? null : DateTime.tryParse(raw)?.toLocal();
    }
    final events = allEvents.where((event) {
      final holiday = event['isHoliday'] == true;
      final date = eventDate(event);
      switch (_eventFilter) {
        case 'Personal':
          return !holiday;
        case 'Holidays & Festivals':
          return holiday;
        case 'Today / This Week':
          if (date == null) return false;
          final day = DateTime(date.year, date.month, date.day);
          return !day.isBefore(today) && day.isBefore(today.add(const Duration(days: 7)));
        default:
          return true;
      }
    }).toList();

    return Column(
      children: [
        ListTile(
          title: Text(_calendar.user?.email ?? 'Connected account'),
          subtitle: const Text('All selected calendars · Next 90 days'),
          trailing: TextButton(
            onPressed: _calendar.isBusy
                ? null
                : () => _run(_calendar.disconnect),
            child: const Text('Disconnect'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            spacing: 6,
            children: ['All', 'Personal', 'Holidays & Festivals', 'Today / This Week']
                .map((filter) => ChoiceChip(
                      label: Text(filter),
                      selected: _eventFilter == filter,
                      onSelected: (_) => setState(() => _eventFilter = filter),
                    ))
                .toList(),
          ),
        ),
        SwitchListTile(
          value: SettingsService.instance.includePublicHolidays,
          title: const Text('Show Public Holidays & Festivals'),
          subtitle: const Text('Include subscribed and regional Google holiday calendars.'),
          onChanged: (value) async {
            await SettingsService.instance.setIncludePublicHolidays(value);
            if (mounted) await _run(_calendar.refreshEvents);
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: DropdownButtonFormField<String>(
            value: SettingsService.instance.calendarHolidayRegion,
            decoration: const InputDecoration(labelText: 'Holiday region'),
            items: const [
              DropdownMenuItem(value: 'IN', child: Text('India')),
              DropdownMenuItem(value: 'US', child: Text('United States')),
            ],
            onChanged: (value) async {
              if (value == null) return;
              await SettingsService.instance.setCalendarHolidayRegion(value);
              if (mounted) await _run(_calendar.refreshEvents);
            },
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: events.isEmpty
              ? const Center(child: Text('No events match this filter in the next 90 days.'))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                  itemCount: events.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final event = events[index];
                    final date = eventDate(event);
                    final holiday = event['isHoliday'] == true;
                    final allDay = event['isAllDay'] == true;
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: holiday
                            ? const Color(0xFFD6A84B).withValues(alpha: .16)
                            : Theme.of(context).colorScheme.primary.withValues(alpha: .12),
                        child: Icon(
                          holiday ? Icons.celebration_rounded : Icons.event_rounded,
                          color: holiday ? const Color(0xFFD6A84B) : Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      title: Text((event['summary'] ?? 'Untitled event').toString()),
                      subtitle: Text([
                        date == null
                            ? 'Date unavailable'
                            : allDay
                                ? DateFormat.yMMMd().format(date)
                                : DateFormat.yMMMd().add_jm().format(date),
                        (event['calendarSummary'] ?? 'Google Calendar').toString(),
                      ].join(' · ')),
                      trailing: holiday
                          ? const Chip(
                              label: Text('HOLIDAY'),
                              visualDensity: VisualDensity.compact,
                            )
                          : null,
                    );
                  },
                ),
        ),
      ],
    );
  }}
