import 'package:flutter/material.dart';

/// A row of chips: "All" plus one chip per department.
/// Hidden when there are no departments.
class DeptFilter extends StatelessWidget {
  final List<String> departments;
  final String selected; // 'All' or a department name
  final ValueChanged<String> onChanged;

  const DeptFilter({super.key, required this.departments, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    if (departments.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Row(children: [
        for (final d in ['All', ...departments])
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(d == 'All' ? 'All departments' : d),
              selected: selected == d,
              onSelected: (_) => onChanged(d),
            ),
          ),
      ]),
    );
  }
}

bool inDept(String department, String selected) => selected == 'All' || department.trim() == selected;
