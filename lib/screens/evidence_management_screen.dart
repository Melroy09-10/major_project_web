import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'case_details_screen.dart';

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

// ── URL helpers ───────────────────────────────────────────────────────────────

String _annotatedUrl(String storedPath) {
  if (storedPath.isEmpty) return '';
  final name = storedPath.replaceAll('\\', '/').split('/').last;
  return '$_kEvidenceBase/annotated_images/$name';
}

String _imageUrl(String storedPath) {
  if (storedPath.isEmpty) return '';
  final name = storedPath.replaceAll('\\', '/').split('/').last;
  return '$_kEvidenceBase/images/$name';
}

String _filenameToTimestamp(String path) {
  final name = path.replaceAll('\\', '/').split('/').last;
  final noExt = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
  // Format: 20260605_122833
  if (noExt.length >= 15) {
    final d = noExt;
    try {
      final dt = DateTime(
        int.parse(d.substring(0, 4)),
        int.parse(d.substring(4, 6)),
        int.parse(d.substring(6, 8)),
        int.parse(d.substring(9, 11)),
        int.parse(d.substring(11, 13)),
        int.parse(d.substring(13, 15)),
      );
      return '${dt.day.toString().padLeft(2,'0')}/'
             '${dt.month.toString().padLeft(2,'0')}/'
             '${dt.year}  '
             '${dt.hour.toString().padLeft(2,'0')}:'
             '${dt.minute.toString().padLeft(2,'0')}:'
             '${dt.second.toString().padLeft(2,'0')}';
    } catch (_) {}
  }
  return noExt;
}

String _formatTime(String iso) {
  try {
    final dt = DateTime.parse(iso).toLocal();
    const m = ['Jan','Feb','Mar','Apr','May','Jun',
                'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${m[dt.month - 1]} ${dt.day}, ${dt.year}  '
           '${dt.hour.toString().padLeft(2,'0')}:'
           '${dt.minute.toString().padLeft(2,'0')}';
  } catch (_) { return iso; }
}

Color _levelColor(String level) {
  switch (level.toLowerCase()) {
    case 'critical': return _kRed;
    case 'high':     return _kOrange;
    case 'medium':   return _kYellow;
    default:         return _kGreen;
  }
}

Color _statusColor(String status) {
  switch (status.toLowerCase()) {
    case 'open':          return _kRed;
    case 'investigating': return _kYellow;
    case 'closed':        return _kGreen;
    default:              return _kMuted;
  }
}

IconData _weaponIcon(String weapon) {
  switch (weapon.toLowerCase()) {
    case 'gun':      return Icons.crisis_alert;
    case 'knife':    return Icons.colorize;
    case 'scissors': return Icons.content_cut;
    default:         return Icons.warning_amber;
  }
}

// ── Main screen ───────────────────────────────────────────────────────────────

class EvidenceManagementScreen extends StatefulWidget {
  const EvidenceManagementScreen({super.key});

  @override
  State<EvidenceManagementScreen> createState() =>
      _EvidenceManagementScreenState();
}

class _EvidenceManagementScreenState extends State<EvidenceManagementScreen> {
  final _db = FirebaseFirestore.instance;

  String _filterStatus = 'All';
  String _filterLevel  = 'All';
  String _searchQuery  = '';
  final  _searchCtrl   = TextEditingController();

  static const _statuses = ['All', 'Open', 'Investigating', 'Closed'];
  static const _levels   = ['All', 'Low', 'Medium', 'High', 'Critical'];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<QueryDocumentSnapshot> _applyFilters(
      List<QueryDocumentSnapshot> docs) {
    return docs.where((doc) {
      final d      = doc.data() as Map<String, dynamic>;
      final status = (d['status']      as String? ?? '').toLowerCase();
      final level  = (d['threatLevel'] as String? ?? '').toLowerCase();
      final weapon = (d['weaponType']  as String? ?? '').toLowerCase();
      final camera = (d['cameraName']  as String? ?? '').toLowerCase();
      final loc    = (d['location']    as String? ?? '').toLowerCase();
      final caseId = (d['caseId']      as String? ?? '').toLowerCase();
      final pids   = List<String>.from(d['personIds'] as List? ?? [])
          .join(',').toLowerCase();

      final passStatus = _filterStatus == 'All' ||
          status == _filterStatus.toLowerCase();
      final passLevel  = _filterLevel == 'All' ||
          level == _filterLevel.toLowerCase();
      final q = _searchQuery;
      final passSearch = q.isEmpty ||
          caseId.contains(q) ||
          weapon.contains(q) ||
          camera.contains(q) ||
          loc.contains(q)    ||
          level.contains(q)  ||
          pids.contains(q);

      return passStatus && passLevel && passSearch;
    }).toList();
  }

  Future<void> _changeStatus(String docId, String current) async {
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
            child: Row(children: [
              Container(
                width: 10, height: 10,
                decoration: BoxDecoration(
                    color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 10),
              Text(s, style: TextStyle(
                color: s == current ? Colors.white : _kMuted,
                fontWeight: s == current
                    ? FontWeight.bold : FontWeight.normal,
              )),
              if (s == current) ...[
                const SizedBox(width: 6),
                const Icon(Icons.check, size: 14, color: _kGreen),
              ],
            ]),
          );
        }).toList(),
      ),
    );
    if (picked != null && picked != current) {
      await _db.collection('cases').doc(docId).update({'status': picked});
    }
  }

  Future<void> _deleteCase(String docId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: _kBorder),
        ),
        title: const Text('Delete Case',
            style: TextStyle(color: Colors.white, fontSize: 16)),
        content: const Text(
          'Remove this case record? Evidence images on the server are not deleted.',
          style: TextStyle(color: _kMuted, fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel',
                style: TextStyle(color: _kMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _kRed,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _db.collection('cases').doc(docId).delete();
    }
  }

  void _openCase(Map<String, dynamic> data, String docId) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            CaseDetailsScreen(caseId: docId, initialData: data),
      ),
    );
  }

  void _openGallery(Map<String, dynamic> data) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.88),
      builder: (_) => _GalleryDialog(caseData: data),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg,
      body: StreamBuilder<QuerySnapshot>(
        stream: _db
            .collection('cases')
            .orderBy('timestampMillis', descending: true)
            .snapshots(),
        builder: (ctx, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
                child: CircularProgressIndicator(color: _kBlue));
          }
          if (snapshot.hasError) {
            return _buildError(snapshot.error.toString());
          }

          final allDocs  = snapshot.data?.docs ?? [];
          final filtered = _applyFilters(allDocs);

          final openCount   = allDocs.where((d) =>
              (d.data() as Map)['status'] == 'Open').length;
          final closedCount = allDocs.where((d) =>
              (d.data() as Map)['status'] == 'Closed').length;
          final investCount = allDocs.where((d) =>
              (d.data() as Map)['status'] == 'Investigating').length;

          return Column(children: [
            _buildStatsRow(
                allDocs.length, openCount, investCount, closedCount),
            _buildSearchBar(),
            _buildStatusFilter(),
            _buildLevelFilter(),
            if (allDocs.isEmpty)
              Expanded(child: _buildEmptyState())
            else if (filtered.isEmpty)
              Expanded(child: _buildNoResults())
            else
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final doc  = filtered[i];
                    final data = doc.data() as Map<String, dynamic>;
                    return _CaseCard(
                      docId:    doc.id,
                      data:     data,
                      onView:   () => _openCase(data, doc.id),
                      onGallery: () => _openGallery(data),
                      onStatus: () => _changeStatus(
                          doc.id,
                          data['status'] as String? ?? 'Open'),
                      onDelete: () => _deleteCase(doc.id),
                    );
                  },
                ),
              ),
          ]);
        },
      ),
    );
  }

  // ── Stats ──────────────────────────────────────────────────────────────────

  Widget _buildStatsRow(
      int total, int open, int investigating, int closed) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Row(children: [
        _StatBox(label: 'Total Cases', value: total,
            color: _kBlue),
        const SizedBox(width: 8),
        _StatBox(label: 'Open',        value: open,
            color: _kRed),
        const SizedBox(width: 8),
        _StatBox(label: 'Investigating', value: investigating,
            color: _kYellow),
        const SizedBox(width: 8),
        _StatBox(label: 'Closed',      value: closed,
            color: _kGreen),
      ]),
    );
  }

  // ── Search ─────────────────────────────────────────────────────────────────

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: TextField(
        controller: _searchCtrl,
        style: const TextStyle(color: Colors.white, fontSize: 13),
        onChanged: (v) =>
            setState(() => _searchQuery = v.toLowerCase().trim()),
        decoration: InputDecoration(
          hintText:
              'Search by Case ID, Weapon, Camera, Person ID…',
          hintStyle: const TextStyle(color: _kDim, fontSize: 12),
          prefixIcon:
              const Icon(Icons.search, color: _kMuted, size: 20),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon:
                      const Icon(Icons.clear, color: _kMuted, size: 18),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _searchQuery = '');
                  },
                )
              : null,
          filled: true,
          fillColor: _kCard,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _kBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _kBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _kBlue, width: 1.5),
          ),
        ),
      ),
    );
  }

  // ── Filters ────────────────────────────────────────────────────────────────

  Widget _buildStatusFilter() {
    return SizedBox(
      height: 44,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        scrollDirection: Axis.horizontal,
        children: _statuses.map((s) {
          final active = _filterStatus == s;
          final color  = s == 'All' ? _kBlue : _statusColor(s);
          return GestureDetector(
            onTap: () => setState(() => _filterStatus = s),
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(
                  horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: active
                    ? color.withValues(alpha: 0.15) : _kCard,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: active
                      ? color.withValues(alpha: 0.6) : _kBorder,
                ),
              ),
              child: Text(s,
                  style: TextStyle(
                    color: active ? color : _kMuted,
                    fontSize: 12,
                    fontWeight: active
                        ? FontWeight.w600 : FontWeight.normal,
                  )),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildLevelFilter() {
    return SizedBox(
      height: 40,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
        scrollDirection: Axis.horizontal,
        children: _levels.map((level) {
          final active = _filterLevel == level;
          final color  = level == 'All' ? _kBlue : _levelColor(level);
          return GestureDetector(
            onTap: () => setState(() => _filterLevel = level),
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: active
                    ? color.withValues(alpha: 0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: active
                      ? color.withValues(alpha: 0.5) : _kBorder,
                ),
              ),
              child: Text(level,
                  style: TextStyle(
                    color: active ? color : _kMuted,
                    fontSize: 11,
                    fontWeight: active
                        ? FontWeight.w600 : FontWeight.normal,
                  )),
            ),
          );
        }).toList(),
      ),
    );
  }

  // ── Empty / error states ───────────────────────────────────────────────────

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 80, height: 80,
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _kBorder),
            ),
            child: const Icon(Icons.folder_open_outlined,
                size: 40, color: _kDim),
          ),
          const SizedBox(height: 20),
          const Text('No cases yet',
              style: TextStyle(
                  color: _kMuted,
                  fontSize: 16,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          const Text(
            'Cases are created automatically when weapons are detected.',
            style: TextStyle(color: _kDim, fontSize: 13),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildNoResults() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.search_off, size: 48, color: _kDim),
          const SizedBox(height: 12),
          const Text('No matching cases',
              style: TextStyle(color: _kMuted, fontSize: 14)),
        ],
      ),
    );
  }

  Widget _buildError(String err) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: _kYellow, size: 48),
            const SizedBox(height: 16),
            Text(
              err.contains('index') || err.contains('Index')
                  ? 'Firestore index required.\nOpen the link in the console to create it.'
                  : 'Error loading cases',
              style: const TextStyle(
                  color: _kMuted, fontSize: 14, height: 1.5),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Case card ─────────────────────────────────────────────────────────────────

class _CaseCard extends StatelessWidget {
  final String               docId;
  final Map<String, dynamic> data;
  final VoidCallback         onView;
  final VoidCallback         onGallery;
  final VoidCallback         onStatus;
  final VoidCallback         onDelete;

  const _CaseCard({
    required this.docId,
    required this.data,
    required this.onView,
    required this.onGallery,
    required this.onStatus,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final caseId     = data['caseId']      as String? ?? docId;
    final status     = data['status']      as String? ?? 'Open';
    final weapon     = data['weaponType']  as String? ?? '—';
    final threat     = data['threatLevel'] as String? ?? '—';
    final cameraName = data['cameraName']  as String? ?? '—';
    final floor      = data['floor']       as String? ?? '—';
    final location   = data['location']    as String? ?? '—';
    final openedAt   = data['openedAt']    as String? ?? '';
    final personIds  = List<String>.from(
        data['personIds'] as List? ?? []);
    final imgCount   = (data['imageCount']  as num? ?? 0).toInt();
    final annPaths   = List<String>.from(
        data['annotatedImagePaths'] as List? ?? []);
    final imgPaths   = List<String>.from(
        data['imagePaths'] as List? ?? []);

    final lc  = _levelColor(threat);
    final sc  = _statusColor(status);

    // Pick best thumbnail
    final thumbUrl = annPaths.isNotEmpty
        ? _annotatedUrl(annPaths.first)
        : imgPaths.isNotEmpty
            ? _imageUrl(imgPaths.first)
            : '';

    final hasImages = imgCount > 0 || annPaths.isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: lc.withValues(alpha: 0.3)),
      ),
      child: Column(children: [
        // ── Card body ────────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Thumbnail
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 80, height: 65,
                  child: thumbUrl.isNotEmpty
                      ? Stack(fit: StackFit.expand, children: [
                          Image.network(
                            thumbUrl,
                            fit: BoxFit.cover,
                            loadingBuilder: (_, child, progress) =>
                                progress == null
                                    ? child
                                    : Container(
                                        color: _kBg,
                                        child: const Center(
                                          child: SizedBox(
                                              width: 16, height: 16,
                                              child:
                                                  CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: _kBlue)),
                                        )),
                            errorBuilder: (_, __, ___) => Container(
                              color: _kBg,
                              child: const Icon(
                                  Icons.broken_image_outlined,
                                  color: _kDim, size: 26),
                            ),
                          ),
                          if (imgCount > 1)
                            Positioned(
                              bottom: 3, right: 3,
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(
                                        horizontal: 5, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.black
                                      .withValues(alpha: 0.75),
                                  borderRadius:
                                      BorderRadius.circular(4),
                                ),
                                child: Text('$imgCount',
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        fontWeight:
                                            FontWeight.bold)),
                              ),
                            ),
                        ])
                      : Container(
                          color: _kBg,
                          child: const Icon(
                              Icons.image_not_supported_outlined,
                              color: _kDim, size: 26),
                        ),
                ),
              ),
              const SizedBox(width: 12),

              // Info column
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Case ID + status badge
                    Row(children: [
                      _Pill(label: caseId, color: _kBlue),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: onStatus,
                        child: _Pill(
                            label: status.toUpperCase(),
                            color: sc,
                            tapHint: true),
                      ),
                    ]),
                    const SizedBox(height: 6),

                    // Weapon + threat level
                    Row(children: [
                      Icon(_weaponIcon(weapon),
                          color: lc, size: 14),
                      const SizedBox(width: 5),
                      Text(weapon,
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                      const SizedBox(width: 8),
                      _Pill(label: threat.toUpperCase(),
                          color: lc),
                    ]),
                    const SizedBox(height: 5),

                    // Location
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      _InfoChip(icon: Icons.layers_outlined,
                          label: floor),
                      _InfoChip(icon: Icons.location_on_outlined,
                          label: location),
                    ]),
                    const SizedBox(height: 4),

                    // Persons + image count + timestamp
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      if (personIds.isNotEmpty)
                        _InfoChip(
                          icon: Icons.people_outline,
                          label: personIds.length <= 3
                              ? personIds.join(', ')
                              : '${personIds.take(3).join(', ')} +${personIds.length - 3}',
                        ),
                      _InfoChip(
                        icon: Icons.photo_library_outlined,
                        label: '$imgCount image${imgCount != 1 ? 's' : ''}',
                      ),
                      if (openedAt.isNotEmpty)
                        _InfoChip(
                          icon: Icons.schedule_outlined,
                          label: _formatTime(openedAt),
                        ),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),

        // ── Action bar ───────────────────────────────────────────────────
        Container(
          decoration: const BoxDecoration(
              border: Border(
                  top: BorderSide(color: Color(0xFF21262D)))),
          padding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Row(children: [
            // View Case
            TextButton.icon(
              onPressed: onView,
              icon: const Icon(Icons.folder_open_outlined,
                  size: 14, color: _kBlue),
              label: const Text('View Case',
                  style: TextStyle(color: _kBlue, fontSize: 11)),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),

            // View Gallery (only if there are images)
            if (hasImages) ...[
              Container(
                width: 1, height: 14,
                color: const Color(0xFF30363D),
                margin: const EdgeInsets.symmetric(horizontal: 6),
              ),
              TextButton.icon(
                onPressed: onGallery,
                icon: Icon(Icons.photo_library_outlined,
                    size: 14,
                    color: lc.withValues(alpha: 0.85)),
                label: Text('View Gallery',
                    style: TextStyle(
                        color: lc.withValues(alpha: 0.85),
                        fontSize: 11)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],

            const Spacer(),

            // Camera name chip
            _InfoChip(
                icon: Icons.videocam_outlined,
                label: cameraName),

            const SizedBox(width: 6),

            // Delete
            IconButton(
              icon: const Icon(Icons.delete_outline,
                  color: _kDim, size: 17),
              onPressed: onDelete,
              tooltip: 'Delete case',
              constraints:
                  const BoxConstraints(minWidth: 30, minHeight: 30),
              padding: EdgeInsets.zero,
            ),
          ]),
        ),
      ]),
    );
  }
}

// ── Gallery dialog ────────────────────────────────────────────────────────────

class _GalleryDialog extends StatefulWidget {
  final Map<String, dynamic> caseData;
  const _GalleryDialog({required this.caseData});

  @override
  State<_GalleryDialog> createState() => _GalleryDialogState();
}

class _GalleryDialogState extends State<_GalleryDialog> {
  int? _fullscreenIndex;

  List<String> get _urls {
    final ann = List<String>.from(
        widget.caseData['annotatedImagePaths'] as List? ?? []);
    final raw = List<String>.from(
        widget.caseData['imagePaths'] as List? ?? []);
    // Prefer annotated; fall back to raw
    if (ann.isNotEmpty) return ann.map(_annotatedUrl).toList();
    return raw.map(_imageUrl).toList();
  }

  @override
  Widget build(BuildContext context) {
    final caseId   = widget.caseData['caseId']      as String? ?? '';
    final weapon   = widget.caseData['weaponType']  as String? ?? '—';
    final threat   = widget.caseData['threatLevel'] as String? ?? '—';
    final camera   = widget.caseData['cameraName']  as String? ?? '—';
    final floor    = widget.caseData['floor']       as String? ?? '';
    final location = widget.caseData['location']    as String? ?? '';
    final pids     = List<String>.from(
        widget.caseData['personIds'] as List? ?? []);
    final lc       = _levelColor(threat);
    final urls     = _urls;

    if (_fullscreenIndex != null) {
      return _buildFullscreen(urls, _fullscreenIndex!);
    }

    return Dialog(
      backgroundColor: _kCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: lc.withValues(alpha: 0.3)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 640),
        child: Column(children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 10, 12),
            child: Row(children: [
              Icon(Icons.photo_library_outlined, color: lc, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Evidence Gallery — $caseId',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      '${urls.length} image${urls.length != 1 ? 's' : ''}  ·  $weapon  ·  $threat',
                      style: TextStyle(
                          color: lc.withValues(alpha: 0.8),
                          fontSize: 11),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, color: _kMuted, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
            ]),
          ),

          // Case meta row
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: Wrap(spacing: 12, runSpacing: 6, children: [
              _InfoChip(icon: Icons.layers_outlined,
                  label: floor.isNotEmpty ? floor : '—'),
              _InfoChip(icon: Icons.location_on_outlined,
                  label: location.isNotEmpty ? location : '—'),
              _InfoChip(icon: Icons.videocam_outlined, label: camera),
              if (pids.isNotEmpty)
                _InfoChip(
                    icon: Icons.people_outline,
                    label: pids.take(4).join(', ')),
            ]),
          ),

          const Divider(color: Color(0xFF21262D), height: 1),

          // Image grid
          Expanded(
            child: urls.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                            Icons.image_not_supported_outlined,
                            color: _kDim, size: 48),
                        const SizedBox(height: 12),
                        const Text('No images available',
                            style: TextStyle(
                                color: _kMuted, fontSize: 14)),
                        const SizedBox(height: 6),
                        const Text(
                          'Backend must be running to load images.',
                          style: TextStyle(
                              color: _kDim, fontSize: 11),
                        ),
                      ],
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(14),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 200,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 4 / 3,
                    ),
                    itemCount: urls.length,
                    itemBuilder: (ctx, i) =>
                        _GalleryThumb(
                          url: urls[i],
                          index: i,
                          timestamp: _filenameToTimestamp(urls[i]),
                          weapon: weapon,
                          threat: threat,
                          lc: lc,
                          personId: i < pids.length ? pids[i] : null,
                          onTap: () =>
                              setState(() => _fullscreenIndex = i),
                        ),
                  ),
          ),
        ]),
      ),
    );
  }

  Widget _buildFullscreen(List<String> urls, int idx) {
    final pids = List<String>.from(
        widget.caseData['personIds'] as List? ?? []);
    final weapon   = widget.caseData['weaponType']  as String? ?? '—';
    final threat   = widget.caseData['threatLevel'] as String? ?? '—';
    final camera   = widget.caseData['cameraName']  as String? ?? '—';
    final conf     = widget.caseData['confidence']  as num?;
    final confPct  = conf != null
        ? '${(conf * 100).toStringAsFixed(0)}%' : null;
    final personId = idx < pids.length ? pids[idx] : null;
    final lc       = _levelColor(threat);

    return Dialog(
      backgroundColor: Colors.black,
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900, maxHeight: 720),
        child: Stack(children: [
          // Zoomable image
          Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 5.0,
              child: Image.network(
                urls[idx],
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Container(
                  color: _kCard,
                  child: const Icon(Icons.broken_image_outlined,
                      color: _kDim, size: 60),
                ),
              ),
            ),
          ),

          // Back button
          Positioned(
            top: 10, left: 10,
            child: _FloatingBtn(
              icon: Icons.arrow_back_rounded,
              onTap: () => setState(() => _fullscreenIndex = null),
            ),
          ),

          // Close
          Positioned(
            top: 10, right: 10,
            child: _FloatingBtn(
              icon: Icons.close_rounded,
              onTap: () => Navigator.pop(context),
            ),
          ),

          // Nav arrows
          if (idx > 0)
            Positioned(
              left: 10,
              top: 0, bottom: 0,
              child: Center(
                child: _FloatingBtn(
                  icon: Icons.chevron_left_rounded,
                  onTap: () => setState(() => _fullscreenIndex = idx - 1),
                ),
              ),
            ),
          if (idx < urls.length - 1)
            Positioned(
              right: 10,
              top: 0, bottom: 0,
              child: Center(
                child: _FloatingBtn(
                  icon: Icons.chevron_right_rounded,
                  onTap: () => setState(() => _fullscreenIndex = idx + 1),
                ),
              ),
            ),

          // Bottom meta bar
          Positioned(
            bottom: 0, left: 0, right: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.9),
                    Colors.transparent,
                  ],
                ),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  if (personId != null)
                    _MetaChip(Icons.person_pin_outlined,
                        personId, _kBlue),
                  _MetaChip(Icons.crisis_alert_outlined,
                      weapon, lc),
                  _MetaChip(Icons.shield_outlined,
                      threat, lc),
                  _MetaChip(Icons.videocam_outlined,
                      camera, _kMuted),
                  if (confPct != null)
                    _MetaChip(Icons.bar_chart_rounded,
                        confPct, _kMuted),
                  _MetaChip(Icons.schedule_outlined,
                      _filenameToTimestamp(urls[idx]), _kMuted),
                  Text(
                    '${idx + 1} / ${urls.length}',
                    style: const TextStyle(
                        color: _kDim, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

// ── Gallery thumbnail ─────────────────────────────────────────────────────────

class _GalleryThumb extends StatelessWidget {
  final String  url;
  final int     index;
  final String  timestamp;
  final String  weapon;
  final String  threat;
  final Color   lc;
  final String? personId;
  final VoidCallback onTap;

  const _GalleryThumb({
    required this.url,
    required this.index,
    required this.timestamp,
    required this.weapon,
    required this.threat,
    required this.lc,
    required this.onTap,
    this.personId,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.network(
              url,
              fit: BoxFit.cover,
              loadingBuilder: (_, child, progress) =>
                  progress == null
                      ? child
                      : Container(
                          color: _kBg,
                          child: const Center(
                            child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: _kBlue),
                          )),
              errorBuilder: (_, __, ___) => Container(
                color: _kBg,
                child: const Icon(
                    Icons.broken_image_outlined,
                    color: _kDim, size: 28),
              ),
            ),
            // Top overlay: index + threat badge
            Positioned(
              top: 5, left: 5, right: 5,
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text('#${index + 1}',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.bold)),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: lc.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(threat,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.bold)),
                ),
              ]),
            ),
            // Bottom overlay: timestamp
            Positioned(
              bottom: 0, left: 0, right: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 5, vertical: 4),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.8),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: Text(
                  timestamp,
                  style: const TextStyle(
                      color: Colors.white70, fontSize: 8),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Small reusable widgets ────────────────────────────────────────────────────

class _StatBox extends StatelessWidget {
  final String label;
  final int    value;
  final Color  color;
  const _StatBox({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: _kCard,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _kBorder),
        ),
        child: Column(children: [
          Text('$value',
              style: TextStyle(
                  color: color,
                  fontSize: 20,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 3),
          Text(label,
              style: const TextStyle(
                  color: _kMuted, fontSize: 10),
              textAlign: TextAlign.center),
        ]),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color  color;
  final bool   tapHint;
  const _Pill({
    required this.label,
    required this.color,
    this.tapHint = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: tapHint
            ? Border.all(color: color.withValues(alpha: 0.5))
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: TextStyle(
                  color: color,
                  fontSize: 9,
                  fontWeight: FontWeight.w700)),
          if (tapHint) ...[
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down, size: 12, color: color),
          ],
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String   label;
  const _InfoChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 11, color: _kDim),
      const SizedBox(width: 4),
      Text(label.isNotEmpty ? label : '—',
          style: const TextStyle(color: _kMuted, fontSize: 11)),
    ]);
  }
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String   label;
  final Color    color;
  const _MetaChip(this.icon, this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 12, color: color),
      const SizedBox(width: 4),
      Text(label, style: TextStyle(color: color, fontSize: 11)),
    ]);
  }
}

class _FloatingBtn extends StatelessWidget {
  final IconData     icon;
  final VoidCallback onTap;
  const _FloatingBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36, height: 36,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.65),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white24),
        ),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }
}
