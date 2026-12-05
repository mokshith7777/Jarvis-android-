import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/google_calendar_service.dart';

class GoogleCalendarScreen extends StatefulWidget {
  const GoogleCalendarScreen({super.key});

  @override
  State<GoogleCalendarScreen> createState() => _GoogleCalendarScreenState();
}

class _GoogleCalendarScreenState extends State<GoogleCalendarScreen> {
  final GoogleCalendarService _calendar = GoogleCalendarService.instance;

  @override
  void initState() {
    super.initState();
    _calendar.addListener(_onChanged);
  }

  @override
  void dispose() {
    _calendar.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  Future<void> _createEvent() async {
    final titleController = TextEditingController();
    final descriptionController = TextEditingController();
    DateTime start = DateTime.now().add(const Duration(hours: 1));
    start = DateTime(start.year, start.month, start.day, start.hour + 1);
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
                  decoration: const InputDecoration(labelText: 'Description (optional)'),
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
                      firstDate: DateTime.now().subtract(const Duration(days: 1)),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (date == null || !dialogContext.mounted) return;
                    final time = await showTimePicker(
                      context: dialogContext,
                      initialTime: TimeOfDay.fromDateTime(start),
                    );
                    if (time == null) return;
                    setDialogState(() {
                      start = DateTime(date.year, date.month, date.day, time.hour, time.minute);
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
    await _run(() => _calendar.createEvent(
      title: title,
      description: description,
      start: start,
      end: start.add(const Duration(hours: 1)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final user = _calendar.user;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Google Calendar'),
        actions: [
          if (user != null)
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
        child: _calendar.isBusy
            ? const Center(child: CircularProgressIndicator())
            : user == null
                ? _connectView()
                : _eventList(),
      ),
      floatingActionButton: user == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _createEvent,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Create event'),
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
              'Connect Google Calendar',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              'Sign in with Google and grant calendar event access to view and create events in your primary calendar.',
              textAlign: TextAlign.center,
            ),
            if (_calendar.error != null) ...[
              const SizedBox(height: 12),
              Text(_calendar.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => _run(_calendar.connect),
              icon: const Icon(Icons.login_rounded),
              label: const Text('Connect Google account'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _eventList() {
    final events = _calendar.events;
    return Column(
      children: [
        ListTile(
          title: Text(_calendar.user?.email ?? 'Connected account'),
          subtitle: const Text('Primary calendar · Next 30 days'),
          trailing: TextButton(
            onPressed: () => _run(_calendar.disconnect),
            child: const Text('Disconnect'),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: events.isEmpty
              ? const Center(child: Text('No upcoming events in the next 30 days.'))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                  itemCount: events.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final event = events[index];
                    final start = event['start'] as Map<String, dynamic>? ?? {};
                    final rawDate = start['dateTime'] ?? start['date'];
                    final date = rawDate == null ? null : DateTime.tryParse(rawDate.toString())?.toLocal();
                    return ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.event_rounded)),
                      title: Text((event['summary'] ?? 'Untitled event').toString()),
                      subtitle: Text(date == null
                          ? 'All-day or time unavailable'
                          : DateFormat.yMMMd().add_jm().format(date)),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
