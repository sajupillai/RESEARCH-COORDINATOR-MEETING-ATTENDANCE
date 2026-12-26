import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../csv_utils.dart';
import '../db.dart';
import '../research_profile.dart';
import '../session.dart';
import 'page_banner.dart';

const _scopusColor = Color(0xFFE9711C);
const _scholarColor = Color(0xFF4285F4);
const _rgColor = Color(0xFF00A894);
const _orcidColor = Color(0xFF7CB342);

Future<void> _open(BuildContext context, String url) async {
  if (url.isEmpty) return;
  final u = Uri.tryParse(url.startsWith('http') ? url : 'https://$url');
  if (u == null || !await launchUrl(u, mode: LaunchMode.externalApplication)) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open the link.')));
  }
}

/// Research profiles: my own on top; HOD / principal / management also see
/// everyone in their scope, with totals and an Excel export.
class ResearchProfilesScreen extends StatefulWidget {
  const ResearchProfilesScreen({super.key});

  @override
  State<ResearchProfilesScreen> createState() => _ResearchProfilesScreenState();
}

class _ResearchProfilesScreenState extends State<ResearchProfilesScreen> {
  late Stream<List<ResearchProfile>> _all = ResearchDb.instance.allStream();

  /// Loads the list again from the server.
  Future<void> _reload() async {
    setState(() => _all = ResearchDb.instance.allStream(fresh: true));
    await Future<void>.delayed(const Duration(milliseconds: 600));
  }
  String _filter = '';

  Future<void> _setKey() async {
    final c = TextEditingController(text: await ResearchDb.instance.openAlexKey());
    if (!mounted) return;
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('OpenAlex API key'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Free. Create an account at openalex.org, then copy the key from openalex.org/settings/api. '
              'It lets "Refresh from ORCID" fill citations and h-index automatically.'),
          TextField(controller: c, decoration: const InputDecoration(labelText: 'API key')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    if (v == null) return;
    await ResearchDb.instance.setOpenAlexKey(v);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('OpenAlex key saved.')));
  }

  Future<void> _setScopusKey() async {
    final (key, token) = await ResearchDb.instance.scopusKey();
    if (!mounted) return;
    final k = TextEditingController(text: key);
    final t = TextEditingController(text: token);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Scopus (Elsevier) API key'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Register at dev.elsevier.com with your institution email and create an API key. '
              'Scopus data is given only to institutions that subscribe to Scopus.'),
          TextField(controller: k, decoration: const InputDecoration(labelText: 'API key')),
          TextField(
            controller: t,
            decoration: const InputDecoration(
              labelText: 'Institution token (optional)',
              helperText: 'From Elsevier support; lets it work outside the college Wi-Fi.',
            ),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;
    await ResearchDb.instance.setScopusKey(k.text, t.text);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Scopus key saved.')));
  }

  @override
  Widget build(BuildContext context) {
    const colors = PageColors.publications;
    final me = Session.instance.current!;
    final seesOthers = AppDb.instance.viewer?.seesOthers ?? false;
    return Scaffold(
      appBar: colouredAppBar(title: 'Research profiles', colors: colors, actions: [
        if (me.isAdmin)
          PopupMenuButton<String>(
            onSelected: (v) => v == 'scopus' ? _setScopusKey() : _setKey(),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'key', child: Text('OpenAlex key')),
              PopupMenuItem(value: 'scopus', child: Text('Scopus key')),
            ],
          ),
      ]),
      body: StreamBuilder<List<ResearchProfile>>(
        stream: _all,
        builder: (context, snap) {
          final list = snap.data ?? const <ResearchProfile>[];
          final mine = list.where((p) => p.ownerUid == me.uid).firstOrNull;
          final others = list.where((p) => p.ownerUid != me.uid && !p.isEmpty).toList();
          final f = _filter.trim().toLowerCase();
          final shown = f.isEmpty
              ? others
              : others.where((p) => p.ownerName.toLowerCase().contains(f) || p.department.toLowerCase().contains(f)).toList();
          final withData = list.where((p) => !p.isEmpty).toList();
          final total = withData.fold<int>(0, (s, p) => s + p.bestCitations);
          final hs = withData.map((p) => p.bestH).where((h) => h > 0).toList();
          final avgH = hs.isEmpty ? 0.0 : hs.reduce((a, b) => a + b) / hs.length;
          final stale = withData.where((p) => p.isStale(DateTime.now())).length;
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(bottom: 40), children: [
            PageBanner(
              icon: Icons.school,
              colors: colors,
              text: seesOthers
                  ? 'Citations and h-index from Scopus, Google Scholar, ResearchGate and ORCID. '
                      'Each faculty member keeps their own profile up to date.'
                  : 'Your Scopus, Google Scholar, ResearchGate and ORCID details in one place. '
                      'Update the numbers every few months.',
              figures: seesOthers
                  ? [
                      ('${withData.length}', 'profiles'),
                      (NumberFormat.decimalPattern('en_IN').format(total), 'citations'),
                      (avgH.toStringAsFixed(1), 'avg h-index'),
                      ('$stale', 'need update'),
                    ]
                  : [],
            ),
            if (seesOthers)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: FilledButton.icon(
                  onPressed: () =>
                      Navigator.push(context, MaterialPageRoute(builder: (_) => const ResearchDashboardScreen())),
                  icon: const Icon(Icons.bar_chart),
                  label: const Text('Open the interactive dashboard'),
                ),
              ),
            _MyProfileCard(profile: mine),
            if (seesOthers) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
                child: Row(children: [
                  Expanded(
                    child: Text('Faculty profiles (${others.length})',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  TextButton.icon(
                    onPressed: withData.isEmpty
                        ? null
                        : () => shareCsv('Research_profiles_${DateFormat('yyyyMMdd').format(DateTime.now())}.csv',
                            profileRows(withData)),
                    icon: Icon(kIsWeb ? Icons.download : Icons.table_view),
                    label: Text(kIsWeb ? 'Download all (Excel)' : 'All (Excel)'),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: TextField(
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search name or department'),
                  onChanged: (v) => setState(() => _filter = v),
                ),
              ),
              if (others.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No other profiles yet. Ask faculty to open R&D → Research profile and fill in their details.'),
                ),
              for (var i = 0; i < shown.length; i++) _ProfileTile(rank: i + 1, p: shown[i]),
            ],
          ]),
          );
        },
      ),
    );
  }
}

class _MyProfileCard extends StatelessWidget {
  final ResearchProfile? profile;
  const _MyProfileCard({required this.profile});

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final stale = p == null || p.isStale(DateTime.now());
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            colouredIcon(Icons.person_search, PageColors.publications.first),
            const SizedBox(width: 12),
            const Expanded(child: Text('My research profile', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            FilledButton.icon(
              onPressed: () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => ResearchProfileEditor(existing: profile))),
              icon: Icon(p == null || p.isEmpty ? Icons.add : Icons.edit, size: 18),
              label: Text(p == null || p.isEmpty ? 'Fill in' : 'Update'),
            ),
          ]),
          const SizedBox(height: 10),
          if (p == null || p.isEmpty)
            const Text('Add your Scopus Author ID, Google Scholar and ResearchGate links, ORCID iD and citation numbers.')
          else ...[
            _MetricsRow(p: p),
            const SizedBox(height: 8),
            _LinksRow(p: p),
            const SizedBox(height: 6),
            Text(
              p.updated == null ? 'Never updated' : 'Last updated ${DateFormat('d MMM yyyy').format(p.updated!)}',
              style: TextStyle(fontSize: 12, color: stale ? Colors.deepOrange : null),
            ),
            if (stale)
              const Text('More than 6 months old: please update your numbers.',
                  style: TextStyle(fontSize: 12, color: Colors.deepOrange)),
          ],
        ]),
      ),
    );
  }
}

class _MetricsRow extends StatelessWidget {
  final ResearchProfile p;
  const _MetricsRow({required this.p});

  Widget _box(String source, Color c, List<(String, int?)> values) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.withValues(alpha: 0.3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(source, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c)),
          const SizedBox(height: 2),
          Text(values.where((v) => v.$2 != null).map((v) => '${v.$1} ${v.$2}').join('  •  '),
              style: const TextStyle(fontSize: 13)),
        ]),
      );

  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, children: [
        if (p.scopusCitations != null || p.scopusH != null)
          _box('Scopus', _scopusColor, [('Citations', p.scopusCitations), ('h', p.scopusH), ('Docs', p.scopusDocs)]),
        if (p.scholarCitations != null || p.scholarH != null)
          _box('Google Scholar', _scholarColor, [('Citations', p.scholarCitations), ('h', p.scholarH), ('i10', p.scholarI10)]),
        if (p.rgCitations != null) _box('ResearchGate', _rgColor, [('Citations', p.rgCitations)]),
        if (p.oaCitations != null) _box('OpenAlex (ORCID)', _orcidColor, [('Citations', p.oaCitations), ('h', p.oaH), ('i10', p.oaI10)]),
      ]);
}

class _LinksRow extends StatelessWidget {
  final ResearchProfile p;
  const _LinksRow({required this.p});

  @override
  Widget build(BuildContext context) => Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (label, url, c) in [
          ('Scopus', p.scopusUrl, _scopusColor),
          ('Google Scholar', p.scholarUrl, _scholarColor),
          ('ResearchGate', p.rgUrl, _rgColor),
          ('ORCID', p.orcidUrl, _orcidColor),
          ('Web of Science', p.wosUrl, const Color(0xFF5E33BF)),
        ])
          if (url.isNotEmpty)
            ActionChip(
              avatar: Icon(Icons.open_in_new, size: 16, color: c),
              label: Text(label),
              onPressed: () => _open(context, url),
            ),
      ]);
}

class _ProfileTile extends StatelessWidget {
  final int rank;
  final ResearchProfile p;
  const _ProfileTile({required this.rank, required this.p});

  @override
  Widget build(BuildContext context) {
    final stale = p.isStale(DateTime.now());
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: ExpansionTile(
        leading: CircleAvatar(
          backgroundColor: PageColors.publications.first.withValues(alpha: 0.12),
          child: Text('$rank', style: TextStyle(color: PageColors.publications.first, fontWeight: FontWeight.w700)),
        ),
        title: Text(p.ownerName),
        subtitle: Text([
          if (p.department.isNotEmpty) p.department,
          'Citations ${p.bestCitations}',
          'h-index ${p.bestH}',
          if (stale) 'needs update',
        ].join(' • ')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MetricsRow(p: p),
          const SizedBox(height: 8),
          _LinksRow(p: p),
          if (p.updated != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Last updated ${DateFormat('d MMM yyyy').format(p.updated!)}', style: const TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

/// Edit my own research profile.
class ResearchProfileEditor extends StatefulWidget {
  final ResearchProfile? existing;
  const ResearchProfileEditor({super.key, this.existing});

  @override
  State<ResearchProfileEditor> createState() => _ResearchProfileEditorState();
}

class _ResearchProfileEditorState extends State<ResearchProfileEditor> {
  late final ResearchProfile? _e = widget.existing;
  late final _scopusId = TextEditingController(text: _e?.scopusId ?? '');
  late final _scopusCit = TextEditingController(text: _e?.scopusCitations?.toString() ?? '');
  late final _scopusH = TextEditingController(text: _e?.scopusH?.toString() ?? '');
  late final _scholarUrl = TextEditingController(text: _e?.scholarUrl ?? '');
  late final _scholarCit = TextEditingController(text: _e?.scholarCitations?.toString() ?? '');
  late final _scholarH = TextEditingController(text: _e?.scholarH?.toString() ?? '');
  late final _scholarI10 = TextEditingController(text: _e?.scholarI10?.toString() ?? '');
  late final _rgUrl = TextEditingController(text: _e?.rgUrl ?? '');
  late final _rgCit = TextEditingController(text: _e?.rgCitations?.toString() ?? '');
  late final _orcid = TextEditingController(text: _e?.orcid ?? '');
  late final _wos = TextEditingController(text: _e?.wosId ?? '');
  OpenAlexStats? _oa;
  ScopusStats? _sc;
  bool _fetchingScopus = false;
  bool _fetching = false;
  bool _saving = false;

  ResearchProfile _build(String dept) {
    final me = Session.instance.current!;
    final base = ResearchProfile(
      ownerUid: me.uid,
      ownerName: me.name,
      department: _e?.department.isNotEmpty == true ? _e!.department : dept,
      scopusId: normalizeScopusId(_scopusId.text),
      scholarUrl: _scholarUrl.text.trim(),
      rgUrl: _rgUrl.text.trim(),
      orcid: normalizeOrcid(_orcid.text) ?? _orcid.text.trim(),
      wosId: _wos.text.trim(),
      scopusCitations: parseCount(_scopusCit.text),
      scopusH: parseCount(_scopusH.text),
      scopusDocs: _e?.scopusDocs,
      scopusUpdated: _e?.scopusUpdated,
      scholarCitations: parseCount(_scholarCit.text),
      scholarH: parseCount(_scholarH.text),
      scholarI10: parseCount(_scholarI10.text),
      rgCitations: parseCount(_rgCit.text),
      oaCitations: _e?.oaCitations,
      oaH: _e?.oaH,
      oaI10: _e?.oaI10,
      oaWorks: _e?.oaWorks,
      oaUpdated: _e?.oaUpdated,
      updated: DateTime.now(),
    );
    final withOa = _oa == null ? base : base.withOpenAlex(_oa!);
    return _sc == null ? withOa : withOa.withScopus(_sc!);
  }

  /// Saves straight after a successful refresh, so nobody forgets to.
  /// A failure is shown (not hidden), so the person knows it did not save.
  Future<void> _autoSave() async {
    final dept = await AppDb.instance.myDepartment();
    await ResearchDb.instance.save(_build(dept));
  }

  Future<void> _refresh() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _fetching = true);
    try {
      final s = await ResearchDb.instance.fetchOpenAlex(_orcid.text);
      setState(() {
        _oa = s;
        if (_scopusId.text.trim().isEmpty && s.scopusId.isNotEmpty) _scopusId.text = s.scopusId;
        _orcid.text = normalizeOrcid(_orcid.text) ?? _orcid.text;
      });
      await _autoSave();
      messenger.showSnackBar(SnackBar(
          content: Text('Saved. OpenAlex: ${s.citations} citations, h-index ${s.hIndex}, i10 ${s.i10} (${s.works} works).')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<void> _refreshScopus() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _fetchingScopus = true);
    try {
      final s = await ResearchDb.instance.fetchScopus(_scopusId.text);
      setState(() {
        _sc = s;
        _scopusId.text = normalizeScopusId(_scopusId.text);
        _scopusCit.text = '${s.citations}';
        _scopusH.text = '${s.hIndex}';
        if (_orcid.text.trim().isEmpty && s.orcid.isNotEmpty) _orcid.text = s.orcid;
      });
      await _autoSave();
      messenger.showSnackBar(SnackBar(
          content: Text('Saved. Scopus${s.name.isEmpty ? '' : ' (${s.name})'}: ${s.citations} citations, '
              'h-index ${s.hIndex}, ${s.documents} documents.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _fetchingScopus = false);
    }
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    if (_orcid.text.trim().isNotEmpty && normalizeOrcid(_orcid.text) == null) {
      messenger.showSnackBar(const SnackBar(content: Text('The ORCID iD should have 16 digits, e.g. 0000-0002-1825-0097.')));
      return;
    }
    setState(() => _saving = true);
    try {
      final dept = await AppDb.instance.myDepartment();
      await ResearchDb.instance.save(_build(dept));
      messenger.showSnackBar(const SnackBar(content: Text('Research profile saved.')));
      nav.pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not save: $e')));
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _section(String title, Color c, String hint, List<Widget> fields) => Card(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Text(title, style: TextStyle(fontWeight: FontWeight.w700, color: c, fontSize: 15)),
            ]),
            if (hint.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(hint, style: const TextStyle(fontSize: 12))),
            ...fields,
          ]),
        ),
      );

  Widget _num(TextEditingController c, String label) => Expanded(
        child: TextField(controller: c, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: label)),
      );

  @override
  Widget build(BuildContext context) {
    final oa = _oa;
    return Scaffold(
      appBar: colouredAppBar(refresh: false, title: 'My research profile', colors: PageColors.publications, actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: Colors.white),
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.only(bottom: 48), children: [
        const PageBanner(
          icon: Icons.person_search,
          colors: PageColors.publications,
          text: 'Copy the numbers from your Scopus, Google Scholar and ResearchGate pages. '
              'With an ORCID iD, OpenAlex citations fill in automatically.',
        ),
        _section('ORCID / OpenAlex', _orcidColor, 'Free, automatic. Your ORCID page should list your publications.', [
          TextField(
            controller: _orcid,
            decoration: const InputDecoration(labelText: 'ORCID iD', hintText: '0000-0002-1825-0097'),
          ),
          const SizedBox(height: 8),
          Row(children: [
            FilledButton.icon(
              onPressed: _fetching ? null : _refresh,
              icon: _fetching
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.sync),
              label: const Text('Refresh from ORCID'),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                oa != null
                    ? '${oa.citations} citations • h ${oa.hIndex} • i10 ${oa.i10}'
                    : (_e?.oaCitations != null ? 'Last: ${_e?.oaCitations} citations • h ${_e?.oaH} • i10 ${_e?.oaI10}' : ''),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ]),
        ]),
        _section('Scopus', _scopusColor, 'Author ID is in your Scopus author page link (authorId=…). Refresh fills the numbers automatically.', [
          TextField(controller: _scopusId, decoration: const InputDecoration(labelText: 'Scopus Author ID or link')),
          const SizedBox(height: 8),
          Row(children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _scopusColor),
              onPressed: _fetchingScopus ? null : _refreshScopus,
              icon: _fetchingScopus
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.sync),
              label: const Text('Refresh from Scopus'),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _sc != null
                    ? '${_sc!.documents} documents'
                    : (_e?.scopusUpdated != null ? 'Last: ${DateFormat('d MMM yyyy').format(_e!.scopusUpdated!)}' : 'Or type the numbers below'),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ]),
          Row(children: [_num(_scopusCit, 'Citations'), const SizedBox(width: 12), _num(_scopusH, 'h-index')]),
        ]),
        _section('Google Scholar', _scholarColor, 'Open your Scholar profile, copy the link, and the numbers in the "Cited by" box.', [
          TextField(
            controller: _scholarUrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: 'Profile link', hintText: 'https://scholar.google.com/citations?user=…'),
          ),
          Row(children: [
            _num(_scholarCit, 'Citations'),
            const SizedBox(width: 12),
            _num(_scholarH, 'h-index'),
            const SizedBox(width: 12),
            _num(_scholarI10, 'i10-index'),
          ]),
        ]),
        _section('ResearchGate', _rgColor, '', [
          TextField(
            controller: _rgUrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: 'Profile link', hintText: 'https://www.researchgate.net/profile/…'),
          ),
          Row(children: [_num(_rgCit, 'Citations'), const Spacer()]),
        ]),
        _section('Web of Science', const Color(0xFF5E33BF), '', [
          TextField(controller: _wos, decoration: const InputDecoration(labelText: 'ResearcherID (optional)')),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: FilledButton.icon(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: const Icon(Icons.save),
            label: const Text('Save'),
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- Dashboard

/// Interactive research dashboard for admin, management, the principal
/// (everyone) and HODs (their department). Tap a box, a department, an h-index
/// column or a name.
class ResearchDashboardScreen extends StatefulWidget {
  const ResearchDashboardScreen({super.key});

  @override
  State<ResearchDashboardScreen> createState() => _ResearchDashboardScreenState();
}

class _ResearchDashboardScreenState extends State<ResearchDashboardScreen> {
  static const _blue = Color(0xFF0277BD);
  late final Stream<List<ResearchProfile>> _all = ResearchDb.instance.allStream();
  final _number = NumberFormat.decimalPattern('en_IN');

  ProfileSource _source = ProfileSource.best;
  bool _byH = false; // false: citations, true: h-index
  bool _staleOnly = false;
  String? _dept;
  int? _band;
  String? _open; // uid of the opened person

  void _set(VoidCallback change) => setState(() {
        change();
        _open = null;
      });

  void _showAll() => _set(() {
        _staleOnly = false;
        _dept = null;
        _band = null;
      });

  String _deptOf(ResearchProfile p) => p.department.trim().isEmpty ? 'No department' : p.department.trim();

  Color _barColour(bool strong) => strong ? _blue : _blue.withValues(alpha: 0.35);

  Widget _box(String value, String label, {required bool on, required VoidCallback onTap}) {
    final scheme = Theme.of(context).colorScheme;
    final ink = on ? Colors.white : scheme.onSurface;
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        child: Card(
          margin: const EdgeInsets.all(5),
          color: on ? _blue : null,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: ink)),
                Text(label, style: TextStyle(fontSize: 13, color: ink)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String title, String help, List<Widget> children) => Card(
        margin: const EdgeInsets.fromLTRB(5, 6, 5, 6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            Text(help, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 6),
            ...children,
          ]),
        ),
      );

  Widget _deptBar(String name, double value, double max) => Semantics(
        button: true,
        selected: _dept == name,
        child: InkWell(
          onTap: () => _set(() => _dept = _dept == name ? null : name),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(name)),
                const SizedBox(width: 8),
                Text(_byH ? (value == 0 ? 'None' : value.toStringAsFixed(1)) : _number.format(value.round()),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 5),
              FractionallySizedBox(
                widthFactor: max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0).toDouble(),
                child: Container(
                  height: 12,
                  decoration: BoxDecoration(
                    color: _barColour(_dept == null || _dept == name),
                    borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );

  Widget _column(int band, int count, int max) => Expanded(
        child: Semantics(
          button: true,
          selected: _band == band,
          child: InkWell(
            onTap: () => _set(() => _band = _band == band ? null : band),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(children: [
                Text('$count', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Container(
                  width: 34,
                  height: max == 0 ? 0.0 : 84.0 * count / max,
                  decoration: BoxDecoration(
                    color: _barColour(_band == null || _band == band),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  ),
                ),
                const Divider(height: 1, thickness: 1),
                const SizedBox(height: 6),
                Text(kHBands[band]),
              ]),
            ),
          ),
        ),
      );

  Widget _person(int rank, ResearchProfile p) {
    final value = _byH ? p.hFrom(_source) : p.citationsFrom(_source);
    final opened = _open == p.ownerUid;
    final updated = p.updated == null ? 'never updated' : 'updated ${DateFormat('MMM yyyy').format(p.updated!)}';
    String show(int? n) => n == null ? 'Not given' : _number.format(n);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(height: 1),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Text('$rank'),
        minLeadingWidth: 24,
        title: Text(p.ownerName, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text('${_deptOf(p)}, $updated${p.isStale(DateTime.now()) ? ' (needs update)' : ''}'),
        trailing: Text(show(value), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        onTap: () => setState(() => _open = opened ? null : p.ownerUid),
      ),
      if (opened) ...[
        Table(
          columnWidths: const {0: FlexColumnWidth(2), 1: FlexColumnWidth(), 2: FlexColumnWidth()},
          children: [
            for (final (source, citations, h) in [
              ('Source', 'Citations', 'h-index'),
              ('Scopus', show(p.scopusCitations), show(p.scopusH)),
              ('Google Scholar', show(p.scholarCitations), show(p.scholarH)),
              ('OpenAlex', show(p.oaCitations), show(p.oaH)),
              ('ResearchGate', show(p.rgCitations), ''),
            ])
              TableRow(children: [
                Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(source)),
                Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(citations, textAlign: TextAlign.right)),
                Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(h, textAlign: TextAlign.right)),
              ]),
          ],
        ),
        const SizedBox(height: 4),
        _LinksRow(p: p),
        const SizedBox(height: 10),
      ],
    ]);
  }

  Widget _content(List<ResearchProfile> all) {
    final now = DateTime.now();
    bool deptOk(ResearchProfile p) => _dept == null || _deptOf(p) == _dept;
    bool staleOk(ResearchProfile p) => !_staleOnly || p.isStale(now);
    bool inBand(ResearchProfile p, int band) {
      final h = p.hFrom(_source);
      return h != null && hBand(h) == band;
    }

    bool bandOk(ResearchProfile p) => _band == null || inBand(p, _band!);
    int value(ResearchProfile p) => (_byH ? p.hFrom(_source) : p.citationsFrom(_source)) ?? -1;

    final shown = [for (final p in all) if (deptOk(p) && staleOk(p) && bandOk(p)) p]
      ..sort((a, b) => value(b) != value(a) ? value(b).compareTo(value(a)) : a.ownerName.compareTo(b.ownerName));
    // Each chart ignores its own choice, so the other bars stay to be tapped.
    final depts = [
      for (final d in {for (final p in all) _deptOf(p)})
        () {
          final people = all.where((p) => _deptOf(p) == d && staleOk(p) && bandOk(p));
          return (d, _byH ? averageH(people, _source) : totalCitations(people, _source).toDouble());
        }(),
    ]..sort((a, b) => b.$2 != a.$2 ? b.$2.compareTo(a.$2) : a.$1.compareTo(b.$1));
    final most = depts.fold<double>(0, (m, d) => d.$2 > m ? d.$2 : m);
    final counts = [
      for (var i = 0; i < kHBands.length; i++) all.where((p) => deptOk(p) && staleOk(p) && inBand(p, i)).length,
    ];
    final tallest = counts.fold<int>(0, (m, c) => c > m ? c : m);
    final stale = all.where((p) => deptOk(p) && bandOk(p) && p.isStale(now)).length;
    final chosen = [
      if (_dept != null) _dept!,
      if (_band != null) 'h-index ${kHBands[_band!]}',
      if (_staleOnly) 'need update',
    ];

    return ListView(padding: const EdgeInsets.fromLTRB(10, 8, 10, 40), children: [
      Row(children: [
        _box('${shown.length}', 'Profiles', on: false, onTap: _showAll),
        _box(_number.format(totalCitations(shown, _source)), 'Citations', on: !_byH, onTap: () => _set(() => _byH = false)),
      ]),
      Row(children: [
        _box(averageH(shown, _source).toStringAsFixed(1), 'Average h-index', on: _byH, onTap: () => _set(() => _byH = true)),
        _box('$stale', 'Need update', on: _staleOnly, onTap: () => _set(() => _staleOnly = !_staleOnly)),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 8, 6, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Numbers from', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          Wrap(spacing: 8, children: [
            for (final s in ProfileSource.values)
              ChoiceChip(
                label: Text(s.label),
                selected: _source == s,
                onSelected: (_) => _set(() {
                  _source = s;
                  _band = null; // the columns are different for each source
                }),
              ),
          ]),
        ]),
      ),
      if (chosen.isNotEmpty)
        Card(
          margin: const EdgeInsets.fromLTRB(5, 6, 5, 6),
          child: ListTile(
            title: Text('Showing ${chosen.join(', ')}'),
            trailing: TextButton(onPressed: _showAll, child: const Text('Show all')),
          ),
        ),
      _section(_byH ? 'Average h-index by department' : 'Citations by department',
          'Tap a department to see only its faculty', [for (final (name, v) in depts) _deptBar(name, v, most)]),
      _section('Faculty by h-index', 'Tap a column to see who is in it', [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < counts.length; i++) _column(i, counts[i], tallest),
        ]),
      ]),
      _section(_byH ? 'Faculty, highest h-index first' : 'Faculty, most cited first', 'Tap a name for all the numbers', [
        if (shown.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Text('No faculty match this choice.')),
        for (var i = 0; i < shown.length; i++) _person(i + 1, shown[i]),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: colouredAppBar(refresh: false, title: 'Research dashboard', colors: PageColors.publications),
        body: StreamBuilder<List<ResearchProfile>>(
          stream: _all,
          builder: (context, snap) {
            if (snap.hasError) {
              return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Could not load: ${snap.error}')));
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final list = snap.data!.where((p) => !p.isEmpty).toList();
            if (list.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No research profiles yet. Ask faculty to fill in their details.', textAlign: TextAlign.center),
                ),
              );
            }
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: _content(list)),
            );
          },
        ),
      );
}
