import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

const _kBlue   = Color(0xFF2979FF);
const _kGreen  = Color(0xFF3FB950);
const _kYellow = Color(0xFFF0A500);
const _kOrange = Color(0xFFE15F00);
const _kRed    = Color(0xFFE53935);
const _kCard   = Color(0xFF161B22);
const _kBorder = Color(0xFF30363D);

class ThreatReportsScreen extends StatelessWidget {
  const ThreatReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('alerts')
          .orderBy('timestampMillis', descending: true)
          .snapshots(),
      builder: (ctx, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(
              child: CircularProgressIndicator(color: _kBlue));
        }
        if (snap.hasError) {
          return Center(
            child: Text('Error loading reports',
                style: const TextStyle(color: Color(0xFF8B949E))),
          );
        }

        final docs = snap.data?.docs ?? [];
        if (docs.isEmpty) {
          return _buildEmpty();
        }

        final allData = docs
            .map((d) => d.data() as Map<String, dynamic>)
            .toList();

        return _ReportBody(allData: allData);
      },
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _kBorder),
            ),
            child: const Icon(Icons.assessment_outlined,
                size: 40, color: Color(0xFF484F58)),
          ),
          const SizedBox(height: 20),
          const Text('No data yet',
              style: TextStyle(
                  color: Color(0xFF8B949E),
                  fontSize: 16,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          const Text('Reports appear here once detections are recorded',
              style: TextStyle(color: Color(0xFF484F58), fontSize: 13)),
        ],
      ),
    );
  }
}

// ── Main report body ──────────────────────────────────────────────────────────

class _ReportBody extends StatelessWidget {
  final List<Map<String, dynamic>> allData;
  const _ReportBody({required this.allData});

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

  @override
  Widget build(BuildContext context) {
    // ── Aggregate counts ──────────────────────────────────────────────────────
    final total      = allData.length;
    final critical   = allData.where((d) => d['threatLevel'] == 'Critical').length;
    final high       = allData.where((d) => d['threatLevel'] == 'High').length;
    final medium     = allData.where((d) => d['threatLevel'] == 'Medium').length;
    final low        = allData.where((d) => d['threatLevel'] == 'Low').length;
    final unresolved = allData.where((d) => d['resolved'] != true).length;
    final resolved   = total - unresolved;

    // Today's count
    final todayStart = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    ).millisecondsSinceEpoch;
    final todayCount = allData
        .where((d) => (d['timestampMillis'] as int? ?? 0) >= todayStart)
        .length;

    // Weapon type counts
    final Map<String, int> weaponCounts = {};
    for (final d in allData) {
      final w = d['weaponType'] as String? ?? 'Unknown';
      weaponCounts[w] = (weaponCounts[w] ?? 0) + 1;
    }
    final sortedWeapons = weaponCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // Camera/location counts
    final Map<String, int> cameraCounts = {};
    for (final d in allData) {
      final cam = d['cameraName'] as String? ?? 'Unknown';
      cameraCounts[cam] = (cameraCounts[cam] ?? 0) + 1;
    }
    final sortedCameras = cameraCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // Average confidence
    final confidenceValues = allData
        .map((d) => d['confidence'] as num?)
        .whereType<num>()
        .toList();
    final avgConfidence = confidenceValues.isNotEmpty
        ? confidenceValues.reduce((a, b) => a + b) / confidenceValues.length
        : null;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Top KPI strip ──────────────────────────────────────────────────
          Row(
            children: [
              _KpiBox(label: 'Total',    value: '$total',      color: _kBlue),
              const SizedBox(width: 8),
              _KpiBox(label: 'Today',    value: '$todayCount', color: _kYellow),
              const SizedBox(width: 8),
              _KpiBox(label: 'Critical', value: '$critical',   color: _kRed),
              const SizedBox(width: 8),
              _KpiBox(label: 'Open',     value: '$unresolved', color: _kOrange),
            ],
          ),
          const SizedBox(height: 14),

          // ── Threat level breakdown ─────────────────────────────────────────
          _SectionHeader(title: 'Threat Level Breakdown'),
          const SizedBox(height: 10),
          _ThreatBreakdown(
            critical:  critical,
            high:      high,
            medium:    medium,
            low:       low,
            total:     total,
          ),
          const SizedBox(height: 14),

          // ── Resolution status ──────────────────────────────────────────────
          _SectionHeader(title: 'Resolution Status'),
          const SizedBox(height: 10),
          _ResolutionRow(resolved: resolved, unresolved: unresolved, total: total),
          const SizedBox(height: 14),

          // ── Avg confidence ─────────────────────────────────────────────────
          if (avgConfidence != null) ...[
            _SectionHeader(title: 'Detection Accuracy'),
            const SizedBox(height: 10),
            _ConfidenceCard(avgConfidence: avgConfidence),
            const SizedBox(height: 14),
          ],

          // ── Weapon type breakdown ──────────────────────────────────────────
          _SectionHeader(title: 'Weapon Type Distribution'),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kBorder),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: sortedWeapons.length,
              separatorBuilder: (context, index) =>
                  const Divider(color: Color(0xFF21262D), height: 1),
              itemBuilder: (ctx, i) {
                final entry  = sortedWeapons[i];
                final pct    = total > 0 ? entry.value / total : 0.0;
                final icon   = _weaponIcon(entry.key);
                return _DistributionTile(
                  icon:  icon,
                  label: entry.key,
                  count: entry.value,
                  pct:   pct,
                  color: _kBlue,
                );
              },
            ),
          ),
          const SizedBox(height: 14),

          // ── Camera/location breakdown ──────────────────────────────────────
          _SectionHeader(title: 'Detections by Camera'),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kBorder),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: sortedCameras.length,
              separatorBuilder: (context, index) =>
                  const Divider(color: Color(0xFF21262D), height: 1),
              itemBuilder: (ctx, i) {
                final entry = sortedCameras[i];
                final pct   = total > 0 ? entry.value / total : 0.0;
                return _DistributionTile(
                  icon:  Icons.videocam_outlined,
                  label: entry.key,
                  count: entry.value,
                  pct:   pct,
                  color: _kOrange,
                );
              },
            ),
          ),
          const SizedBox(height: 14),

          // ── Recent 10 alerts ───────────────────────────────────────────────
          _SectionHeader(title: 'Recent Detections'),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kBorder),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: allData.take(10).length,
              separatorBuilder: (context, index) =>
                  const Divider(color: Color(0xFF21262D), height: 1),
              itemBuilder: (ctx, i) {
                final d = allData[i];
                return _RecentRow(
                    data: d,
                    levelColor: _levelColor(
                        d['threatLevel'] as String? ?? ''));
              },
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

// ── Sub-widgets ───────────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Text(title,
        style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w700));
  }
}

class _KpiBox extends StatelessWidget {
  final String label;
  final String value;
  final Color  color;
  const _KpiBox(
      {required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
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

class _ThreatBreakdown extends StatelessWidget {
  final int critical, high, medium, low, total;
  const _ThreatBreakdown({
    required this.critical,
    required this.high,
    required this.medium,
    required this.low,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final levels = [
      ('Critical', critical, _kRed),
      ('High', high, _kOrange),
      ('Medium', medium, _kYellow),
      ('Low', low, _kGreen),
    ];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        children: levels.map((item) {
          final (label, count, color) = item;
          final pct = total > 0 ? count / total : 0.0;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 60,
                      child: Text(label,
                          style: TextStyle(
                              color: color,
                              fontSize: 12,
                              fontWeight: FontWeight.w600)),
                    ),
                    Expanded(
                      child: Container(
                        height: 8,
                        decoration: BoxDecoration(
                          color: const Color(0xFF21262D),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: pct,
                          child: Container(
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 48,
                      child: Text(
                        '$count  (${(pct * 100).toStringAsFixed(0)}%)',
                        style: const TextStyle(
                            color: Color(0xFF8B949E), fontSize: 11),
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _ResolutionRow extends StatelessWidget {
  final int resolved, unresolved, total;
  const _ResolutionRow(
      {required this.resolved,
      required this.unresolved,
      required this.total});

  @override
  Widget build(BuildContext context) {
    final resPct  = total > 0 ? resolved   / total : 0.0;
    final openPct = total > 0 ? unresolved / total : 0.0;

    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _kBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.check_circle_outline,
                        color: _kGreen, size: 16),
                    const SizedBox(width: 6),
                    const Text('Resolved',
                        style: TextStyle(
                            color: _kGreen, fontSize: 12,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(height: 6),
                Text('$resolved',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.bold)),
                Text('${(resPct * 100).toStringAsFixed(0)}% of total',
                    style: const TextStyle(
                        color: Color(0xFF8B949E), fontSize: 11)),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: unresolved > 0
                    ? _kOrange.withValues(alpha: 0.4)
                    : _kBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.pending_outlined,
                        color: unresolved > 0 ? _kOrange : const Color(0xFF8B949E),
                        size: 16),
                    const SizedBox(width: 6),
                    Text('Open',
                        style: TextStyle(
                            color: unresolved > 0
                                ? _kOrange
                                : const Color(0xFF8B949E),
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(height: 6),
                Text('$unresolved',
                    style: TextStyle(
                        color: unresolved > 0 ? _kOrange : Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.bold)),
                Text('${(openPct * 100).toStringAsFixed(0)}% of total',
                    style: const TextStyle(
                        color: Color(0xFF8B949E), fontSize: 11)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ConfidenceCard extends StatelessWidget {
  final double avgConfidence;
  const _ConfidenceCard({required this.avgConfidence});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kBorder),
      ),
      child: Row(
        children: [
          const Icon(Icons.analytics_outlined, color: _kBlue, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Average Detection Confidence',
                    style: TextStyle(
                        color: Color(0xFF8B949E), fontSize: 11)),
                const SizedBox(height: 4),
                Text(
                  '${(avgConfidence * 100).toStringAsFixed(1)}%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: _kBlue.withValues(alpha: 0.4), width: 3),
            ),
            child: Center(
              child: Text(
                '${(avgConfidence * 100).toStringAsFixed(0)}%',
                style: const TextStyle(
                    color: _kBlue,
                    fontSize: 13,
                    fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DistributionTile extends StatelessWidget {
  final IconData icon;
  final String   label;
  final int      count;
  final double   pct;
  final Color    color;
  const _DistributionTile({
    required this.icon,
    required this.label,
    required this.count,
    required this.pct,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(icon, color: color, size: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 5),
                Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFF21262D),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: pct,
                    child: Container(
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('$count',
                  style: TextStyle(
                      color: color,
                      fontSize: 14,
                      fontWeight: FontWeight.bold)),
              Text('${(pct * 100).toStringAsFixed(0)}%',
                  style: const TextStyle(
                      color: Color(0xFF8B949E), fontSize: 10)),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecentRow extends StatelessWidget {
  final Map<String, dynamic> data;
  final Color levelColor;
  const _RecentRow({required this.data, required this.levelColor});

  String _fmtTime(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    try {
      final dt = DateTime.parse(iso).toLocal();
      final h  = dt.hour.toString().padLeft(2, '0');
      final m  = dt.minute.toString().padLeft(2, '0');
      const months = [
        'Jan','Feb','Mar','Apr','May','Jun',
        'Jul','Aug','Sep','Oct','Nov','Dec',
      ];
      return '${months[dt.month - 1]} ${dt.day}  $h:$m';
    } catch (_) {
      return iso;
    }
  }

  @override
  Widget build(BuildContext context) {
    final weapon     = data['weaponType']  as String? ?? '—';
    final threat     = data['threatLevel'] as String? ?? '—';
    final cameraName = data['cameraName']  as String? ?? '—';
    final confidence = data['confidence']  as num?;
    final resolved   = data['resolved']   as bool? ?? false;
    final ts         = data['timestamp']  as String? ?? '';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 8, height: 8,
            decoration: BoxDecoration(
              color: levelColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(weapon,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: levelColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(threat,
                          style: TextStyle(
                              color: levelColor,
                              fontSize: 9,
                              fontWeight: FontWeight.w700)),
                    ),
                    if (confidence != null) ...[
                      const SizedBox(width: 5),
                      Text(
                        '${(confidence * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(
                            color: Color(0xFF8B949E), fontSize: 10),
                      ),
                    ],
                    if (resolved) ...[
                      const SizedBox(width: 5),
                      const Icon(Icons.check_circle,
                          color: _kGreen, size: 11),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(cameraName,
                    style: const TextStyle(
                        color: Color(0xFF8B949E), fontSize: 10),
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          Text(_fmtTime(ts),
              style: const TextStyle(
                  color: Color(0xFF484F58), fontSize: 10)),
        ],
      ),
    );
  }
}
