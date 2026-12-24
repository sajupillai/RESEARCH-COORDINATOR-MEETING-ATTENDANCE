import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../notices.dart';
import '../session.dart';
import 'funding_tab.dart';
import 'history_screen.dart';
import 'meeting_detail_screen.dart';
import 'page_banner.dart';
import 'research_profile_screen.dart';

/// 🔔 in the app bar, with a red count of new notifications.
class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context) {
    final seen = Session.instance.current?.noticesSeenMs ?? 0;
    return ValueListenableBuilder<List<Notice>>(
      valueListenable: NoticeCenter.instance.notices,
      builder: (context, list, _) {
        final unread = list.where((n) => n.time.millisecondsSinceEpoch > seen).length;
        return IconButton(
          tooltip: 'Notifications',
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen())),
          icon: Badge(
            isLabelVisible: unread > 0,
            label: Text(unread > 9 ? '9+' : '$unread'),
            child: Icon(unread > 0 ? Icons.notifications_active : Icons.notifications_none),
          ),
        );
      },
    );
  }
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late final int _seenBefore = Session.instance.current?.noticesSeenMs ?? 0;

  @override
  void initState() {
    super.initState();
    NoticeCenter.instance.refresh();
    // Opening the list marks everything as read (the badge clears).
    Session.instance.markNoticesSeen().catchError((Object _) {});
  }

  static (IconData, Color) _look(NoticeKind k) => switch (k) {
        NoticeKind.upcoming => (Icons.event, Colors.blue),
        NoticeKind.newMeeting => (Icons.event_available, Colors.indigo),
        NoticeKind.minutes => (Icons.description, Colors.teal),
        NoticeKind.action => (Icons.assignment_ind, Colors.brown),
        NoticeKind.absent => (Icons.cancel, Colors.red),
        NoticeKind.lowAttendance => (Icons.warning_amber, Colors.orange),
        NoticeKind.fundingNew => (Icons.campaign, Colors.purple),
        NoticeKind.fundingDeadline => (Icons.hourglass_bottom, Colors.deepOrange),
        NoticeKind.profile => (Icons.person_search, Colors.blue),
        NoticeKind.host => (Icons.manage_accounts, Colors.teal),
      };

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    if (d.inDays < 7) return '${d.inDays} d ago';
    return DateFormat('d MMM').format(t);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: colouredAppBar(title: 'Notifications', colors: PageColors.notices),
      body: ValueListenableBuilder<List<Notice>>(
        valueListenable: NoticeCenter.instance.notices,
        builder: (context, list, _) {
          if (list.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.notifications_none, size: 56, color: Colors.grey),
                  SizedBox(height: 12),
                  Text('No notifications.\nUpcoming meetings, new minutes, absences and funding deadlines appear here.',
                      textAlign: TextAlign.center),
                ]),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: NoticeCenter.instance.refresh,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: list.length + 1,
              separatorBuilder: (_, i) => i == 0 ? const SizedBox(height: 6) : const Divider(height: 1),
              itemBuilder: (_, index) {
                if (index == 0) {
                  return PageBanner(
                    icon: Icons.notifications_active,
                    colors: PageColors.notices,
                    text: 'Meetings, minutes, actions for you, absences and funding deadlines, newest first.',
                    figures: [
                      ('${list.where((n) => n.time.millisecondsSinceEpoch > _seenBefore).length}', 'new'),
                      ('${list.length}', 'in total'),
                    ],
                  );
                }
                final i = index - 1;
                final n = list[i];
                final (icon, color) = _look(n.kind);
                final isNew = n.time.millisecondsSinceEpoch > _seenBefore;
                return ListTile(
                  tileColor: isNew ? color.withValues(alpha: 0.06) : null,
                  leading: CircleAvatar(
                    backgroundColor: color.withValues(alpha: 0.15),
                    child: Icon(icon, color: color),
                  ),
                  title: Text(n.title, style: TextStyle(fontWeight: isNew ? FontWeight.bold : FontWeight.normal)),
                  subtitle: Text(n.body),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(_ago(n.time), style: const TextStyle(fontSize: 12)),
                    if (isNew)
                      Container(
                        margin: const EdgeInsets.only(top: 4),
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                      ),
                  ]),
                  onTap: n.kind == NoticeKind.profile
                      ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ResearchProfilesScreen()))
                      : n.callId != null
                      ? () => Navigator.push(
                          context, MaterialPageRoute(builder: (_) => FundingCallScreen(callId: n.callId!)))
                      : n.meetingId != null
                      ? () => Navigator.push(
                          context, MaterialPageRoute(builder: (_) => MeetingDetailScreen(meetingId: n.meetingId!)))
                      : n.facultyCode != null
                          ? () => Navigator.push(
                              context, MaterialPageRoute(builder: (_) => HistoryScreen(facultyCode: n.facultyCode!)))
                          : null,
                );
              },
            ),
          );
        },
      ),
    );
  }
}
