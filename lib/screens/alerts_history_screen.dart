import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

const _kEvidenceBase = 'http://127.0.0.1:8765/evidence';

String _evidenceImageUrl(String storedPath) {
  if (storedPath.isEmpty) return '';
  final name = storedPath.replaceAll('\\', '/').split('/').last;
  return '$_kEvidenceBase/images/$name';
}

String _annotatedImageUrl(String storedPath) {
  if (storedPath.isEmpty) return '';
  final name = storedPath.replaceAll('\\', '/').split('/').last;
  return '$_kEvidenceBase/annotated_images/$name';
}

const _kBlue = Color(0xFF2979FF);
const _kGreen = Color(0xFF3FB950);
const _kYellow = Color(0xFFF0A500);
const _kOrange = Color(0xFFE15F00);
const _kRed = Color(0xFFE53935);

String _formatTime(String iso) {
  try {
    final dt = DateTime.parse(iso).toLocal();
    final h  = dt.hour.toString().padLeft(2, '0');
    final m  = dt.minute.toString().padLeft(2, '0');
    final s  = dt.second.toString().padLeft(2, '0');
    const months = [
      'Jan','Feb','Mar','Apr','May','Jun',
      'Jul','Aug','Sep','Oct','Nov','Dec',
    ];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}  $h:$m:$s';
  } catch (_) {
    return iso;
  }
}

class AlertsHistoryScreen extends StatefulWidget {
  const AlertsHistoryScreen({super.key});

  @override
  State<AlertsHistoryScreen> createState() => _AlertsHistoryScreenState();
}

class _AlertsHistoryScreenState extends State<AlertsHistoryScreen> {
  final _firestore = FirebaseFirestore.instance;
  String _filterLevel = 'All';
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

  static const _levels = ['All', 'Low', 'Medium', 'High', 'Critical'];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Color _levelColor(String level) {
    switch (level.toLowerCase()) {
      case 'critical': return _kRed;
      case 'high':     return _kOrange;
      case 'medium':   return _kYellow;
      default:         return _kGreen;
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


  Future<void> _markResolved(String docId, bool current) async {
    await _firestore
        .collection('alerts')
        .doc(docId)
        .update({'resolved': !current});
  }

  Future<void> _deleteAlert(String docId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF30363D)),
        ),
        title: const Text('Delete Alert',
            style: TextStyle(color: Colors.white, fontSize: 16)),
        content: const Text('Remove this alert from history?',
            style: TextStyle(color: Color(0xFF8B949E), fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel',
                style: TextStyle(color: Color(0xFF8B949E))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _kBlue,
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
      await _firestore.collection('alerts').doc(docId).delete();
    }
  }

  List<QueryDocumentSnapshot> _applyFilters(
      List<QueryDocumentSnapshot> docs) {
    return docs.where((doc) {
      final d = doc.data() as Map<String, dynamic>;
      final level    = (d['threatLevel']  as String? ?? '').toLowerCase();
      final weapon   = (d['weaponType']   as String? ?? '').toLowerCase();
      final camera   = (d['cameraName']   as String? ?? '').toLowerCase();
      final location = (d['location']     as String? ?? '').toLowerCase();

      final personId = (d['personId'] as String? ?? '').toLowerCase();

      final passLevel = _filterLevel == 'All' ||
          level == _filterLevel.toLowerCase();
      final passSearch = _searchQuery.isEmpty ||
          weapon.contains(_searchQuery)    ||
          camera.contains(_searchQuery)    ||
          location.contains(_searchQuery)  ||
          level.contains(_searchQuery)     ||
          personId.contains(_searchQuery);

      return passLevel && passSearch;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      body: StreamBuilder<QuerySnapshot>(
        stream: _firestore
            .collection('alerts')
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

          final critCount = allDocs.where((d) =>
              (d.data() as Map)['threatLevel'] == 'Critical').length;
          final highCount = allDocs.where((d) =>
              (d.data() as Map)['threatLevel'] == 'High').length;
          final unresolvedCount = allDocs.where((d) =>
              (d.data() as Map)['resolved'] != true).length;

          return Column(
            children: [
              _buildStatsRow(allDocs.length, critCount,
                  highCount, unresolvedCount),
              _buildFilterBar(),
              _buildSearchBar(),
              if (allDocs.isEmpty)
                Expanded(child: _buildEmptyState())
              else if (filtered.isEmpty)
                Expanded(child: _buildNoResults())
              else
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, i) {
                      final doc  = filtered[i];
                      final data = doc.data() as Map<String, dynamic>;
                      return _AlertCard(
                        docId:     doc.id,
                        data:      data,
                        levelColor: _levelColor(
                            data['threatLevel'] as String? ?? ''),
                        weaponIcon: _weaponIcon(
                            data['weaponType'] as String? ?? ''),
                        formattedTime: _formatTime(
                            data['timestamp'] as String? ?? ''),
                        onResolve: () => _markResolved(
                            doc.id, data['resolved'] as bool? ?? false),
                        onDelete: () => _deleteAlert(doc.id),
                      );
                    },
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  // ── Stats row ────────────────────────────────────────────────────────────

  Widget _buildStatsRow(
      int total, int critical, int high, int unresolved) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Row(
        children: [
          _StatBox(label: 'Total',      value: total,     color: _kBlue),
          const SizedBox(width: 8),
          _StatBox(label: 'Critical',   value: critical,  color: _kRed),
          const SizedBox(width: 8),
          _StatBox(label: 'High',       value: high,      color: _kOrange),
          const SizedBox(width: 8),
          _StatBox(label: 'Unresolved', value: unresolved,color: _kYellow),
        ],
      ),
    );
  }

  // ── Filter chips ─────────────────────────────────────────────────────────

  Widget _buildFilterBar() {
    return SizedBox(
      height: 44,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        scrollDirection: Axis.horizontal,
        children: _levels.map((level) {
          final isSelected = _filterLevel == level;
          final color = level == 'All' ? _kBlue : _levelColor(level);
          return GestureDetector(
            onTap: () => setState(() => _filterLevel = level),
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(
                  horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: isSelected
                    ? color.withValues(alpha: 0.15)
                    : const Color(0xFF161B22),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isSelected
                      ? color.withValues(alpha: 0.6)
                      : const Color(0xFF30363D),
                ),
              ),
              child: Text(
                level,
                style: TextStyle(
                  color: isSelected ? color : const Color(0xFF8B949E),
                  fontSize: 12,
                  fontWeight: isSelected
                      ? FontWeight.w600
                      : FontWeight.normal,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  // ── Search bar ───────────────────────────────────────────────────────────

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: TextField(
        controller: _searchCtrl,
        style: const TextStyle(color: Colors.white, fontSize: 14),
        onChanged: (v) =>
            setState(() => _searchQuery = v.toLowerCase().trim()),
        decoration: InputDecoration(
          hintText: 'Search weapon, camera, location...',
          hintStyle:
              const TextStyle(color: Color(0xFF484F58), fontSize: 13),
          prefixIcon: const Icon(Icons.search,
              color: Color(0xFF8B949E), size: 20),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear,
                      color: Color(0xFF8B949E), size: 18),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _searchQuery = '');
                  },
                )
              : null,
          filled: true,
          fillColor: const Color(0xFF161B22),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFF30363D)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFF30363D)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _kBlue, width: 1.5),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: const Color(0xFF161B22),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF30363D)),
            ),
            child: const Icon(Icons.history,
                size: 40, color: Color(0xFF484F58)),
          ),
          const SizedBox(height: 20),
          const Text('No alerts yet',
              style: TextStyle(
                  color: Color(0xFF8B949E),
                  fontSize: 16,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          const Text('Alerts appear here when weapons are detected',
              style: TextStyle(color: Color(0xFF484F58), fontSize: 13)),
        ],
      ),
    );
  }

  Widget _buildNoResults() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.search_off, size: 48, color: Color(0xFF484F58)),
          const SizedBox(height: 12),
          const Text('No matching alerts',
              style: TextStyle(color: Color(0xFF8B949E), fontSize: 14)),
        ],
      ),
    );
  }

  Widget _buildError(String err) {
    final isIndex = err.contains('index') || err.contains('Index');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: _kYellow, size: 48),
            const SizedBox(height: 16),
            Text(
              isIndex
                  ? 'Firestore index required.\nOpen the link in the console to create it automatically.'
                  : 'Error loading alerts',
              style: const TextStyle(
                  color: Color(0xFF8B949E),
                  fontSize: 14,
                  height: 1.5),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Alert card ────────────────────────────────────────────────────────────────

class _AlertCard extends StatelessWidget {
  final String docId;
  final Map<String, dynamic> data;
  final Color levelColor;
  final IconData weaponIcon;
  final String formattedTime;
  final VoidCallback onResolve;
  final VoidCallback onDelete;

  const _AlertCard({
    required this.docId,
    required this.data,
    required this.levelColor,
    required this.weaponIcon,
    required this.formattedTime,
    required this.onResolve,
    required this.onDelete,
  });

  void _showDetail(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => _AlertDetailDialog(
        data: data,
        levelColor: levelColor,
        weaponIcon: weaponIcon,
        formattedTime: formattedTime,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final threatLevel = data['threatLevel'] as String? ?? '';
    final weaponType  = data['weaponType']  as String? ?? '';
    final location    = data['location']    as String? ?? '';
    final floor       = data['floor']       as String? ?? '';
    final camera      = data['camera']      as String? ?? '';
    final confidence  = data['confidence']  as num?;
    final resolved    = data['resolved']    as bool? ?? false;
    final personId    = data['personId']    as String?;
    final imgPath     = data['imagePath']   as String? ?? '';
    final hasEvidence = imgPath.trim().isNotEmpty;

    return GestureDetector(
      onTap: () => _showDetail(context),
      child: Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: resolved
              ? const Color(0xFF21262D)
              : levelColor.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        children: [
          // ── Header ────────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 10, 10),
            child: Row(
              children: [
                // Weapon icon
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: resolved
                        ? const Color(0xFF161B22)
                        : levelColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: resolved
                          ? const Color(0xFF30363D)
                          : levelColor.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Icon(weaponIcon,
                      color: resolved
                          ? const Color(0xFF484F58)
                          : levelColor,
                      size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            weaponType,
                            style: TextStyle(
                              color: resolved
                                  ? const Color(0xFF8B949E)
                                  : Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Threat level badge
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: levelColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                  color: levelColor.withValues(alpha: 0.4)),
                            ),
                            child: Text(
                              threatLevel.toUpperCase(),
                              style: TextStyle(
                                color: levelColor,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                          if (confidence != null) ...[
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF21262D),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                '${(confidence * 100).toStringAsFixed(0)}%',
                                style: const TextStyle(
                                  color: Color(0xFF8B949E),
                                  fontSize: 9,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                          if (resolved) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF3FB950)
                                    .withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                    color: const Color(0xFF3FB950)
                                        .withValues(alpha: 0.4)),
                              ),
                              child: const Text(
                                'RESOLVED',
                                style: TextStyle(
                                  color: Color(0xFF3FB950),
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        formattedTime,
                        style: const TextStyle(
                            color: Color(0xFF8B949E), fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ── Details ───────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Row(
              children: [
                if (personId != null) ...[
                  _InfoChip(
                    icon: Icons.person_pin_outlined,
                    label: personId,
                  ),
                  const SizedBox(width: 8),
                ],
                _InfoChip(
                  icon: Icons.layers_outlined,
                  label: floor,
                ),
                const SizedBox(width: 8),
                _InfoChip(
                  icon: Icons.videocam_outlined,
                  label: camera,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _InfoChip(
                    icon: Icons.location_on_outlined,
                    label: location,
                    expand: true,
                  ),
                ),
              ],
            ),
          ),

          // ── Evidence thumbnail ────────────────────────────────────────────
          if (hasEvidence)
            GestureDetector(
              onTap: () => _showDetail(context),
              child: Container(
                width: double.infinity,
                height: 120,
                margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF30363D)),
                ),
                clipBehavior: Clip.hardEdge,
                child: Image.network(
                  _evidenceImageUrl(imgPath),
                  fit: BoxFit.cover,
                  loadingBuilder: (_, child, progress) =>
                      progress == null
                          ? child
                          : const Center(
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: _kBlue),
                              ),
                            ),
                  errorBuilder: (_, __, ___) => Container(
                    color: const Color(0xFF0D1117),
                    child: const Center(
                      child: Icon(Icons.broken_image_outlined,
                          color: Color(0xFF484F58), size: 32),
                    ),
                  ),
                ),
              ),
            ),

          // ── Actions ───────────────────────────────────────────────────────
          Container(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Color(0xFF21262D))),
            ),
            padding:
                const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                const Spacer(),
                TextButton.icon(
                  onPressed: onResolve,
                  icon: Icon(
                    resolved
                        ? Icons.refresh
                        : Icons.check_circle_outline,
                    size: 15,
                    color: resolved
                        ? const Color(0xFF8B949E)
                        : const Color(0xFF3FB950),
                  ),
                  label: Text(
                    resolved ? 'Unresolve' : 'Mark Resolved',
                    style: TextStyle(
                      color: resolved
                          ? const Color(0xFF8B949E)
                          : const Color(0xFF3FB950),
                      fontSize: 12,
                    ),
                  ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.delete_outline,
                      color: Color(0xFF484F58), size: 18),
                  onPressed: onDelete,
                  tooltip: 'Delete alert',
                  constraints:
                      const BoxConstraints(minWidth: 32, minHeight: 32),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
        ],
      ),
      ),  // Container
    );    // GestureDetector
  }       // build
}         // _AlertCard

// ── Alert detail dialog ───────────────────────────────────────────────────────

class _AlertDetailDialog extends StatelessWidget {
  final Map<String, dynamic> data;
  final Color    levelColor;
  final IconData weaponIcon;
  final String   formattedTime;

  const _AlertDetailDialog({
    required this.data,
    required this.levelColor,
    required this.weaponIcon,
    required this.formattedTime,
  });

  @override
  Widget build(BuildContext context) {
    final weapon      = data['weaponType']          as String? ?? '—';
    final threat      = data['threatLevel']         as String? ?? '—';
    final cameraName  = data['cameraName']          as String? ?? '—';
    final floor       = data['floor']               as String? ?? '—';
    final camera      = data['camera']              as String? ?? '—';
    final location    = data['location']            as String? ?? '—';
    final confidence  = data['confidence']          as num?;
    final resolved    = data['resolved']            as bool? ?? false;
    final personId    = data['personId']            as String?;
    final firstSeen   = data['firstSeen']           as String?;
    final imgPath     = data['imagePath']           as String? ?? '';
    final annPath     = data['annotatedImagePath']  as String? ?? '';
    final hasEvidence = imgPath.trim().isNotEmpty;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 480),
        decoration: BoxDecoration(
          color: const Color(0xFF0D1117),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: levelColor.withValues(alpha: 0.5), width: 1.5),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: levelColor.withValues(alpha: 0.1),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
                border: Border(
                    bottom: BorderSide(color: levelColor.withValues(alpha: 0.3))),
              ),
              child: Row(
                children: [
                  Icon(weaponIcon, color: levelColor, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      weapon.toUpperCase(),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close,
                        color: Color(0xFF8B949E), size: 18),
                    onPressed: () => Navigator.pop(context),
                    constraints: const BoxConstraints(),
                    padding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Badges row
                  Row(
                    children: [
                      _DetailBadge(
                          label: threat.toUpperCase(),
                          color: levelColor),
                      if (confidence != null) ...[
                        const SizedBox(width: 8),
                        _DetailBadge(
                            label:
                                '${(confidence * 100).toStringAsFixed(0)}% confidence',
                            color: const Color(0xFF8B949E)),
                      ],
                      if (resolved) ...[
                        const SizedBox(width: 8),
                        _DetailBadge(
                            label: 'RESOLVED',
                            color: const Color(0xFF3FB950)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Details grid
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF161B22),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF30363D)),
                    ),
                    child: Column(
                      children: [
                        if (personId != null) ...[
                          _DetailRow(
                              icon: Icons.person_pin_outlined,
                              label: 'Person ID',
                              value: personId),
                          const _Divider(),
                        ],
                        if (firstSeen != null) ...[
                          _DetailRow(
                              icon: Icons.timer_outlined,
                              label: 'First Seen',
                              value: _formatTime(firstSeen)),
                          const _Divider(),
                        ],
                        _DetailRow(
                            icon: Icons.access_time_outlined,
                            label: 'Alert Time',
                            value: formattedTime),
                        const _Divider(),
                        _DetailRow(
                            icon: Icons.videocam_outlined,
                            label: 'Camera System',
                            value: cameraName),
                        const _Divider(),
                        _DetailRow(
                            icon: Icons.layers_outlined,
                            label: 'Floor',
                            value: floor),
                        const _Divider(),
                        _DetailRow(
                            icon: Icons.camera_outlined,
                            label: 'Camera',
                            value: camera),
                        const _Divider(),
                        _DetailRow(
                            icon: Icons.location_on_outlined,
                            label: 'Location',
                            value: location),
                        if (confidence != null) ...[
                          const _Divider(),
                          _DetailRow(
                              icon: Icons.analytics_outlined,
                              label: 'Confidence',
                              value:
                                  '${(confidence * 100).toStringAsFixed(1)}%'),
                        ],
                        const _Divider(),
                        _DetailRow(
                            icon: resolved
                                ? Icons.check_circle_outline
                                : Icons.pending_outlined,
                            label: 'Status',
                            value: resolved ? 'Resolved' : 'Unresolved'),
                      ],
                    ),
                  ),

                  // Evidence image
                  if (hasEvidence) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(Icons.photo_outlined,
                            size: 13, color: Color(0xFF8B949E)),
                        const SizedBox(width: 6),
                        const Text('Evidence Image',
                            style: TextStyle(
                                color: Color(0xFF8B949E),
                                fontSize: 11,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        _annotatedImageUrl(annPath).isNotEmpty
                            ? _annotatedImageUrl(annPath)
                            : _evidenceImageUrl(imgPath),
                        fit: BoxFit.cover,
                        loadingBuilder: (_, child, progress) =>
                            progress == null
                                ? child
                                : const SizedBox(
                                    height: 160,
                                    child: Center(
                                      child: CircularProgressIndicator(
                                          color: _kBlue),
                                    ),
                                  ),
                        errorBuilder: (_, __, ___) => Container(
                          height: 80,
                          decoration: BoxDecoration(
                            color: const Color(0xFF0D1117),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                                color: const Color(0xFF30363D)),
                          ),
                          child: const Center(
                            child: Text(
                              'Image unavailable — backend server must be running',
                              style: TextStyle(
                                  color: Color(0xFF8B949E),
                                  fontSize: 11),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailBadge extends StatelessWidget {
  final String label;
  final Color  color;
  const _DetailBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(label,
          style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5)),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String   label;
  final String   value;
  const _DetailRow(
      {required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 14, color: const Color(0xFF8B949E)),
          const SizedBox(width: 8),
          SizedBox(
            width: 96,
            child: Text('$label:',
                style: const TextStyle(
                    color: Color(0xFF8B949E), fontSize: 12)),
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

class _Divider extends StatelessWidget {
  const _Divider();
  @override
  Widget build(BuildContext context) =>
      const Divider(color: Color(0xFF21262D), height: 1);
}

// ── Small widgets ─────────────────────────────────────────────────────────────

class _StatBox extends StatelessWidget {
  final String label;
  final int value;
  final Color color;
  const _StatBox(
      {required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF161B22),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF30363D)),
        ),
        child: Column(
          children: [
            Text('$value',
                style: TextStyle(
                    color: color,
                    fontSize: 20,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 3),
            Text(label,
                style: const TextStyle(
                    color: Color(0xFF8B949E), fontSize: 10)),
          ],
        ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool expand;
  const _InfoChip(
      {required this.icon, required this.label, this.expand = false});

  @override
  Widget build(BuildContext context) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1117),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF30363D)),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: const Color(0xFF8B949E)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label.isNotEmpty ? label : '—',
              style: const TextStyle(
                  color: Color(0xFF8B949E), fontSize: 11),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    return expand ? chip : chip;
  }
}
