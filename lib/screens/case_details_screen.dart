import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:url_launcher/url_launcher.dart';

const _kBlue   = Color(0xFF2979FF);
const _kGreen  = Color(0xFF3FB950);
const _kYellow = Color(0xFFF0A500);
const _kOrange = Color(0xFFE15F00);
const _kRed    = Color(0xFFE53935);
const _kCard   = Color(0xFF161B22);
const _kBg     = Color(0xFF0D1117);
const _kBorder = Color(0xFF30363D);
const _kMuted  = Color(0xFF8B949E);
const _kDim    = Color(0xFF484F58);

const _kEvidenceBase = 'http://127.0.0.1:8765/evidence';

String _imageUrl(String p) {
  if (p.isEmpty) return '';
  return '$_kEvidenceBase/images/${p.replaceAll('\\', '/').split('/').last}';
}

String _annotatedUrl(String p) {
  if (p.isEmpty) return '';
  return '$_kEvidenceBase/annotated_images/${p.replaceAll('\\', '/').split('/').last}';
}

String _videoUrl(String p) {
  if (p.isEmpty) return '';
  return '$_kEvidenceBase/video_clips/${p.replaceAll('\\', '/').split('/').last}';
}

String _fmt(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  try {
    final dt = DateTime.parse(iso).toLocal();
    final h  = dt.hour.toString().padLeft(2, '0');
    final m  = dt.minute.toString().padLeft(2, '0');
    final s  = dt.second.toString().padLeft(2, '0');
    const mo = ['Jan','Feb','Mar','Apr','May','Jun',
                'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${mo[dt.month - 1]} ${dt.day}, ${dt.year}  $h:$m:$s';
  } catch (_) { return iso; }
}

Color _levelColor(String l) {
  switch (l.toLowerCase()) {
    case 'critical': return _kRed;
    case 'high':     return _kOrange;
    case 'medium':   return _kYellow;
    default:         return _kGreen;
  }
}

Color _statusColor(String s) {
  switch (s.toLowerCase()) {
    case 'open':          return _kRed;
    case 'investigating': return _kYellow;
    case 'closed':        return _kGreen;
    default:              return _kMuted;
  }
}

IconData _weaponIcon(String w) {
  switch (w.toLowerCase()) {
    case 'gun':      return Icons.crisis_alert;
    case 'knife':    return Icons.colorize;
    case 'scissors': return Icons.content_cut;
    default:         return Icons.warning_amber;
  }
}

// ── Screen ────────────────────────────────────────────────────────────────────

class CaseDetailsScreen extends StatefulWidget {
  final String              caseId;
  final Map<String, dynamic> initialData;

  const CaseDetailsScreen({
    super.key,
    required this.caseId,
    required this.initialData,
  });

  @override
  State<CaseDetailsScreen> createState() => _CaseDetailsScreenState();
}

class _CaseDetailsScreenState extends State<CaseDetailsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _db = FirebaseFirestore.instance;

  static const _tabLabels = [
    'Overview', 'Images', 'Persons',
  ];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _changeStatus(String current) async {
    const options = ['Open', 'Investigating', 'Closed'];
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: _kCard,
        title: const Text('Change Case Status',
            style: TextStyle(color: Colors.white, fontSize: 15)),
        children: options.map((s) {
          final color = _statusColor(s);
          return SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, s),
            child: Row(
              children: [
                Container(width: 10, height: 10,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                const SizedBox(width: 10),
                Text(s, style: TextStyle(
                  color: s == current ? Colors.white : _kMuted,
                  fontWeight: s == current ? FontWeight.bold : FontWeight.normal,
                )),
                if (s == current) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.check, size: 14, color: _kGreen),
                ],
              ],
            ),
          );
        }).toList(),
      ),
    );
    if (picked != null && picked != current) {
      await _db.collection('cases').doc(widget.caseId).update({'status': picked});
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _db.collection('cases').doc(widget.caseId).snapshots(),
      builder: (ctx, snapshot) {
        final data = snapshot.hasData && snapshot.data!.exists
            ? (snapshot.data!.data() as Map<String, dynamic>)
            : widget.initialData;

        final caseId  = data['caseId']      as String? ?? widget.caseId;
        final status  = data['status']      as String? ?? 'Open';
        final threat  = data['threatLevel'] as String? ?? '—';
        final statusC = _statusColor(status);
        final levelC  = _levelColor(threat);

        return Scaffold(
          backgroundColor: _kBg,
          appBar: AppBar(
            backgroundColor: _kCard,
            elevation: 0,
            iconTheme: const IconThemeData(color: Colors.white),
            title: Row(
              children: [
                Text(caseId,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 16)),
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: () => _changeStatus(status),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: statusC.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: statusC.withValues(alpha: 0.5)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(status.toUpperCase(),
                            style: TextStyle(
                                color: statusC,
                                fontSize: 10,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(width: 4),
                        Icon(Icons.arrow_drop_down, size: 14,
                            color: statusC),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(49),
              child: Column(
                children: [
                  Container(height: 1, color: _kBorder),
                  TabBar(
                    controller: _tabs,
                    isScrollable: true,
                    tabs: _tabLabels
                        .map((t) => Tab(text: t))
                        .toList(),
                    labelColor: _kBlue,
                    unselectedLabelColor: _kMuted,
                    indicatorColor: _kBlue,
                    dividerColor: Colors.transparent,
                    labelStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                    tabAlignment: TabAlignment.start,
                  ),
                ],
              ),
            ),
          ),
          body: TabBarView(
            controller: _tabs,
            children: [
              _OverviewTab(data: data, levelColor: levelC,
                  onStatusTap: () => _changeStatus(status)),
              _ImagesTab(data: data),
              _PersonsTab(data: data),
            ],
          ),
        );
      },
    );
  }
}

// ── Tab 1: Overview ───────────────────────────────────────────────────────────

class _OverviewTab extends StatelessWidget {
  final Map<String, dynamic> data;
  final Color        levelColor;
  final VoidCallback onStatusTap;

  const _OverviewTab({
    required this.data,
    required this.levelColor,
    required this.onStatusTap,
  });

  @override
  Widget build(BuildContext context) {
    final caseId     = data['caseId']      as String? ?? '—';
    final status     = data['status']      as String? ?? 'Open';
    final weapon     = data['weaponType']  as String? ?? '—';
    final threat     = data['threatLevel'] as String? ?? '—';
    final cameraName = data['cameraName']  as String? ?? '—';
    final floor      = data['floor']       as String? ?? '—';
    final location   = data['location']    as String? ?? '—';
    final openedAt   = data['openedAt']    as String?;
    final lastEvent  = data['lastEventAt'] as String?;
    final closedAt   = data['closedAt']    as String?;
    final imgCount   = (data['imageCount'] as num? ?? 0).toInt();
    final alertCount = (data['alertCount'] as num? ?? 0).toInt();
    final personIds  = List<String>.from(data['personIds'] as List? ?? []);
    final statusC    = _statusColor(status);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Summary chips
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _Badge(label: weapon.toUpperCase(), color: levelColor,
                icon: _weaponIcon(weapon)),
            _Badge(label: threat.toUpperCase(), color: levelColor),
            GestureDetector(
              onTap: onStatusTap,
              child: _Badge(label: status.toUpperCase(), color: statusC,
                  trailing: Icons.arrow_drop_down),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Stats row
        Row(
          children: [
            _MiniStat(label: 'Images',  value: '$imgCount',
                color: _kBlue),
            const SizedBox(width: 8),
            _MiniStat(label: 'Events',  value: '$alertCount',
                color: _kOrange),
            const SizedBox(width: 8),
            _MiniStat(label: 'Persons', value: '${personIds.length}',
                color: _kGreen),
          ],
        ),
        const SizedBox(height: 16),

        // Details card
        _DetailCard(rows: [
          _DetailRow(Icons.tag,             'Case ID',       caseId),
          _DetailRow(Icons.videocam_outlined,'Camera',       cameraName),
          _DetailRow(Icons.layers_outlined,  'Floor',        floor),
          _DetailRow(Icons.location_on_outlined,'Location',  location),
          _DetailRow(Icons.schedule_outlined,'Opened',
              _fmt(openedAt)),
          _DetailRow(Icons.update_outlined,  'Last Event',
              _fmt(lastEvent)),
          if (closedAt != null)
            _DetailRow(Icons.check_circle_outline,'Closed',
                _fmt(closedAt)),
        ]),
      ],
    );
  }
}

// ── Tab 2: Images ─────────────────────────────────────────────────────────────

class _ImagesTab extends StatefulWidget {
  final Map<String, dynamic> data;
  const _ImagesTab({required this.data});
  @override
  State<_ImagesTab> createState() => _ImagesTabState();
}

class _ImagesTabState extends State<_ImagesTab>
    with SingleTickerProviderStateMixin {
  late final TabController _sub;
  final _pageCtrl = PageController();
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _sub = TabController(length: 2, vsync: this);
    _sub.addListener(_onSubChange);
  }

  void _onSubChange() {
    if (_sub.indexIsChanging) return;
    final len = _activePaths.length;
    final p   = _page.clamp(0, len > 0 ? len - 1 : 0);
    setState(() => _page = p);
    if (len > 0) _pageCtrl.jumpToPage(p);
  }

  @override
  void dispose() {
    _sub.removeListener(_onSubChange);
    _sub.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  List<String> get _annPaths =>
      List<String>.from(widget.data['annotatedImagePaths'] as List? ?? []);
  List<String> get _rawPaths =>
      List<String>.from(widget.data['imagePaths'] as List? ?? []);

  List<String> get _activePaths =>
      _sub.index == 0 ? _annPaths : _rawPaths;

  String _urlFor(String p) =>
      _sub.index == 0 ? _annotatedUrl(p) : _imageUrl(p);

  @override
  Widget build(BuildContext context) {
    final paths  = _activePaths;
    final total  = paths.length;
    final safe   = _page.clamp(0, total > 0 ? total - 1 : 0);

    return Column(
      children: [
        TabBar(
          controller: _sub,
          tabs: const [Tab(text: 'Annotated'), Tab(text: 'Original')],
          labelColor: _kBlue,
          unselectedLabelColor: _kMuted,
          indicatorColor: _kBlue,
          dividerColor: _kBorder,
        ),
        Expanded(
          child: total == 0
              ? const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.image_not_supported_outlined,
                          color: _kDim, size: 48),
                      SizedBox(height: 8),
                      Text('No images saved for this case',
                          style: TextStyle(color: _kMuted, fontSize: 13)),
                      SizedBox(height: 4),
                      Text('Make sure the backend server is running',
                          style: TextStyle(color: _kDim, fontSize: 11)),
                    ],
                  ),
                )
              : PageView.builder(
                  controller: _pageCtrl,
                  itemCount: total,
                  onPageChanged: (i) => setState(() => _page = i),
                  itemBuilder: (_, i) {
                    final url = _urlFor(paths[i]);
                    return Padding(
                      padding: const EdgeInsets.all(8),
                      child: InteractiveViewer(
                        child: Image.network(
                          url,
                          fit: BoxFit.contain,
                          loadingBuilder: (_, child, progress) =>
                              progress == null
                                  ? child
                                  : const Center(
                                      child: CircularProgressIndicator(
                                          color: _kBlue)),
                          errorBuilder: (context, error, stack) => Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.broken_image_outlined,
                                    color: _kDim, size: 48),
                                const SizedBox(height: 8),
                                const Text(
                                  'Could not load image.\n'
                                  'Make sure the backend server is running.',
                                  style: TextStyle(
                                      color: _kMuted,
                                      fontSize: 12,
                                      height: 1.5),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (total > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: _kBorder))),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(Icons.chevron_left,
                      color: safe > 0 ? _kMuted : _kDim, size: 22),
                  onPressed: safe > 0
                      ? () => _pageCtrl.previousPage(
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeInOut)
                      : null,
                  constraints:
                      const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                ),
                const Spacer(),
                Text('${safe + 1} / $total',
                    style: const TextStyle(
                        color: _kMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w500)),
                const Spacer(),
                IconButton(
                  icon: Icon(Icons.chevron_right,
                      color: safe < total - 1 ? _kMuted : _kDim, size: 22),
                  onPressed: safe < total - 1
                      ? () => _pageCtrl.nextPage(
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeInOut)
                      : null,
                  constraints:
                      const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

// ── Tab 3: Video ──────────────────────────────────────────────────────────────

class _VideoTab extends StatelessWidget {
  final Map<String, dynamic> data;
  const _VideoTab({required this.data});

  @override
  Widget build(BuildContext context) {
    final videoPath = data['videoPath'] as String? ?? '';
    final url       = _videoUrl(videoPath);
    final filename  = videoPath.replaceAll('\\', '/').split('/').last;

    if (videoPath.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: const [
            Icon(Icons.videocam_off_outlined, color: _kDim, size: 56),
            SizedBox(height: 16),
            Text('No video clip for this case',
                style: TextStyle(color: _kMuted, fontSize: 14)),
            SizedBox(height: 6),
            Text(
              'A clip is recorded automatically around each detection event.',
              style: TextStyle(color: _kDim, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: _kCard,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _kBorder),
              ),
              child: Column(
                children: [
                  const Icon(Icons.video_file_outlined,
                      color: _kBlue, size: 56),
                  const SizedBox(height: 12),
                  Text(filename,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600),
                      textAlign: TextAlign.center),
                  const SizedBox(height: 6),
                  SelectableText(
                    url,
                    style: const TextStyle(
                        color: _kMuted, fontSize: 11),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kBlue,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 12),
                    ),
                    onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.open_in_new,
                        color: Colors.white, size: 18),
                    label: const Text('Open Video in Browser',
                        style: TextStyle(color: Colors.white, fontSize: 14)),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: _kBorder),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: url));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('URL copied to clipboard'),
                          duration: Duration(seconds: 2),
                          backgroundColor: _kCard,
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy, color: _kMuted, size: 16),
                    label: const Text('Copy URL',
                        style: TextStyle(color: _kMuted, fontSize: 13)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Tab 4: Persons ────────────────────────────────────────────────────────────

class _PersonsTab extends StatelessWidget {
  final Map<String, dynamic> data;
  const _PersonsTab({required this.data});

  @override
  Widget build(BuildContext context) {
    final personIds = List<String>.from(data['personIds'] as List? ?? []);

    if (personIds.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: const [
            Icon(Icons.person_off_outlined, color: _kDim, size: 48),
            SizedBox(height: 12),
            Text('No persons tracked in this case',
                style: TextStyle(color: _kMuted, fontSize: 14)),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: personIds.length,
      itemBuilder: (ctx, i) {
        final pid = personIds[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: _kCard,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _kBorder),
          ),
          child: Row(
            children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(
                  color: _kBlue.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: _kBlue.withValues(alpha: 0.4)),
                ),
                child: const Icon(Icons.person, color: _kBlue, size: 18),
              ),
              const SizedBox(width: 14),
              Text(pid,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _kRed.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                      color: _kRed.withValues(alpha: 0.3)),
                ),
                child: const Text('ARMED',
                    style: TextStyle(
                        color: _kRed,
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8)),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ── Tab 5: Timeline ───────────────────────────────────────────────────────────

class _TimelineTab extends StatelessWidget {
  final String caseId;
  const _TimelineTab({required this.caseId});

  String _fmtFull(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      final h  = dt.hour.toString().padLeft(2, '0');
      final m  = dt.minute.toString().padLeft(2, '0');
      final s  = dt.second.toString().padLeft(2, '0');
      const mo = ['Jan','Feb','Mar','Apr','May','Jun',
                  'Jul','Aug','Sep','Oct','Nov','Dec'];
      return '${mo[dt.month - 1]} ${dt.day}  $h:$m:$s';
    } catch (_) { return iso; }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('alerts')
          .where('caseId', isEqualTo: caseId)
          .orderBy('timestampMillis', descending: false)
          .snapshots(),
      builder: (ctx, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
              child: CircularProgressIndicator(color: _kBlue));
        }
        if (snapshot.hasError) {
          final err = snapshot.error.toString();
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.error_outline,
                      color: _kYellow, size: 40),
                  const SizedBox(height: 12),
                  Text(
                    err.contains('index') || err.contains('Index')
                        ? 'Firestore index required for Timeline.\n'
                          'Open the link printed in the server console\n'
                          'to create the index automatically.'
                        : 'Error loading timeline',
                    style: const TextStyle(
                        color: _kMuted, fontSize: 13, height: 1.5),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        }

        final docs = snapshot.data?.docs ?? [];

        if (docs.isEmpty) {
          return const Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.timeline, color: _kDim, size: 48),
                SizedBox(height: 12),
                Text('No alert events linked to this case yet',
                    style: TextStyle(color: _kMuted, fontSize: 13)),
                SizedBox(height: 4),
                Text(
                  'New detections will appear here as the case is active.',
                  style: TextStyle(color: _kDim, fontSize: 11),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: docs.length,
          itemBuilder: (ctx, i) {
            final d       = docs[i].data() as Map<String, dynamic>;
            final ts      = d['timestamp']   as String? ?? '';
            final weapon  = d['weaponType']  as String? ?? '—';
            final threat  = d['threatLevel'] as String? ?? '—';
            final conf    = d['confidence']  as num?;
            final pid     = d['personId']    as String?;
            final levelC  = _levelColor(threat);
            final isLast  = i == docs.length - 1;

            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Timeline stem
                  SizedBox(
                    width: 32,
                    child: Column(
                      children: [
                        Container(
                          width: 10, height: 10,
                          decoration: BoxDecoration(
                            color: levelC, shape: BoxShape.circle,
                            border: Border.all(
                                color: levelC.withValues(alpha: 0.5), width: 2),
                          ),
                        ),
                        if (!isLast)
                          Expanded(
                            child: Container(
                              width: 1,
                              color: _kBorder,
                              margin: const EdgeInsets.symmetric(vertical: 2),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Event card
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _kCard,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: levelC.withValues(alpha: 0.3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(weapon,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13)),
                              const SizedBox(width: 8),
                              _SmallBadge(
                                  label: threat.toUpperCase(),
                                  color: levelC),
                              if (conf != null) ...[
                                const SizedBox(width: 6),
                                _SmallBadge(
                                  label:
                                      '${(conf * 100).toStringAsFixed(0)}%',
                                  color: _kMuted,
                                ),
                              ],
                              if (pid != null) ...[
                                const SizedBox(width: 6),
                                _SmallBadge(label: pid, color: _kBlue),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(_fmtFull(ts),
                              style: const TextStyle(
                                  color: _kDim, fontSize: 10)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

// ── Helper widgets ────────────────────────────────────────────────────────────

class _Badge extends StatelessWidget {
  final String   label;
  final Color    color;
  final IconData? icon;
  final IconData? trailing;
  const _Badge({
    required this.label,
    required this.color,
    this.icon,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: color, size: 14),
            const SizedBox(width: 6),
          ],
          Text(label,
              style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5)),
          if (trailing != null) ...[
            const SizedBox(width: 4),
            Icon(trailing, color: color, size: 14),
          ],
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  final Color  color;
  const _MiniStat(
      {required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: _kCard,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _kBorder),
        ),
        child: Column(
          children: [
            Text(value,
                style: TextStyle(
                    color: color,
                    fontSize: 22,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 2),
            Text(label,
                style: const TextStyle(color: _kMuted, fontSize: 10)),
          ],
        ),
      ),
    );
  }
}

class _DetailCard extends StatelessWidget {
  final List<_DetailRow> rows;
  const _DetailCard({required this.rows});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        children: rows.map((row) {
          final idx = rows.indexOf(row);
          return Column(
            children: [
              if (idx > 0)
                const Divider(
                    color: Color(0xFF21262D), height: 1),
              row,
            ],
          );
        }).toList(),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String   label;
  final String   value;
  const _DetailRow(this.icon, this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 14, color: _kMuted),
          const SizedBox(width: 10),
          SizedBox(
            width: 90,
            child: Text('$label:',
                style: const TextStyle(
                    color: _kMuted, fontSize: 12)),
          ),
          Expanded(
            child: Text(
              value.isNotEmpty ? value : '—',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallBadge extends StatelessWidget {
  final String label;
  final Color  color;
  const _SmallBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label,
          style: TextStyle(
              color: color,
              fontSize: 9,
              fontWeight: FontWeight.bold)),
    );
  }
}
