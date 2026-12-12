import 'package:flutter/material.dart';

import 'screens/faculty_tab.dart';
import 'screens/meetings_tab.dart';
import 'screens/reports_tab.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AttendanceApp());
}

class AttendanceApp extends StatelessWidget {
  const AttendanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RC Meeting Attendance',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1E5AA8),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  // Keys let each tab reload when you switch to it.
  final _meetingsKey = GlobalKey<MeetingsTabState>();
  final _facultyKey = GlobalKey<FacultyTabState>();
  final _reportsKey = GlobalKey<ReportsTabState>();

  void _onTab(int i) {
    setState(() => _index = i);
    switch (i) {
      case 0:
        _meetingsKey.currentState?.reload();
      case 1:
        _facultyKey.currentState?.reload();
      case 2:
        _reportsKey.currentState?.reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          MeetingsTab(key: _meetingsKey),
          FacultyTab(key: _facultyKey),
          ReportsTab(key: _reportsKey),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _onTab,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.event_note), label: 'Meetings'),
          NavigationDestination(icon: Icon(Icons.badge), label: 'Faculty'),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Reports'),
        ],
      ),
    );
  }
}
