import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

const _kBlue   = Color(0xFF2979FF);
const _kGreen  = Color(0xFF3FB950);
const _kRed    = Color(0xFFE53935);
const _kCard   = Color(0xFF161B22);
const _kBg     = Color(0xFF0D1117);
const _kBorder = Color(0xFF30363D);
const _kMuted  = Color(0xFF8B949E);
const _kDim    = Color(0xFF484F58);

class CameraManagementScreen extends StatefulWidget {
  const CameraManagementScreen({super.key});

  @override
  State<CameraManagementScreen> createState() =>
      _CameraManagementScreenState();
}

class _CameraManagementScreenState extends State<CameraManagementScreen> {
  final _db = FirebaseFirestore.instance;

  // ── Add / rename floor ────────────────────────────────────────────────────

  Future<void> _addFloor() async {
    final name = await _showTextDialog(
      title: 'Add Floor',
      hint: 'e.g. Floor 1, Parking, Basement',
      label: 'Floor Name',
    );
    if (name == null || name.trim().isEmpty) return;

    // Determine next order value
    final snap = await _db.collection('locations').orderBy('order').get();
    final nextOrder = snap.docs.length;

    await _db.collection('locations').add({
      'name':    name.trim(),
      'cameras': <String>[],
      'order':   nextOrder,
    });
  }

  Future<void> _renameFloor(String docId, String current) async {
    final name = await _showTextDialog(
      title: 'Rename Floor',
      hint: 'Floor name',
      label: 'Floor Name',
      initial: current,
    );
    if (name == null || name.trim().isEmpty || name.trim() == current) return;
    await _db.collection('locations').doc(docId).update({'name': name.trim()});
  }

  Future<void> _deleteFloor(String docId, String name) async {
    final ok = await _confirm(
      'Delete "$name"?',
      'This will remove the floor and all its cameras. Existing alerts and cases referencing this location are not affected.',
    );
    if (ok != true) return;
    await _db.collection('locations').doc(docId).delete();
  }

  Future<void> _reorderFloor(
      String docId, int currentOrder, int direction, int total) async {
    final newOrder = currentOrder + direction;
    if (newOrder < 0 || newOrder >= total) return;

    // Find the doc that currently holds newOrder and swap
    final snap = await _db
        .collection('locations')
        .where('order', isEqualTo: newOrder)
        .limit(1)
        .get();

    final batch = _db.batch();
    batch.update(_db.collection('locations').doc(docId), {'order': newOrder});
    if (snap.docs.isNotEmpty) {
      batch.update(snap.docs.first.reference, {'order': currentOrder});
    }
    await batch.commit();
  }

  // ── Add / rename / delete camera ─────────────────────────────────────────

  Future<void> _addCamera(String docId, List<String> existing) async {
    final name = await _showTextDialog(
      title: 'Add Camera',
      hint: 'e.g. Main Entrance, Reception',
      label: 'Camera / Location Name',
    );
    if (name == null || name.trim().isEmpty) return;
    if (existing.contains(name.trim())) {
      _snack('A camera with that name already exists on this floor.');
      return;
    }
    await _db.collection('locations').doc(docId).update({
      'cameras': FieldValue.arrayUnion([name.trim()]),
    });
  }

  Future<void> _renameCamera(
      String docId, List<String> cameras, int idx) async {
    final current = cameras[idx];
    final name = await _showTextDialog(
      title: 'Rename Camera',
      hint: 'Camera name',
      label: 'Camera / Location Name',
      initial: current,
    );
    if (name == null || name.trim().isEmpty || name.trim() == current) return;

    final updated = List<String>.from(cameras);
    updated[idx] = name.trim();
    await _db
        .collection('locations')
        .doc(docId)
        .update({'cameras': updated});
  }

  Future<void> _deleteCamera(
      String docId, List<String> cameras, int idx) async {
    final ok = await _confirm(
      'Remove "${cameras[idx]}"?',
      'This camera will no longer appear in the camera selector. Existing evidence is not affected.',
    );
    if (ok != true) return;
    final updated = List<String>.from(cameras)..removeAt(idx);
    await _db
        .collection('locations')
        .doc(docId)
        .update({'cameras': updated});
  }

  // ── Dialogs ───────────────────────────────────────────────────────────────

  Future<String?> _showTextDialog({
    required String title,
    required String hint,
    required String label,
    String initial = '',
  }) async {
    final ctrl = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: _kBorder),
        ),
        title: Text(title,
            style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: _kDim),
            labelText: label,
            labelStyle: const TextStyle(color: _kMuted),
            filled: true,
            fillColor: _kBg,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: _kBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: _kBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: _kBlue),
            ),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: _kMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _kBlue,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Save', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return result;
  }

  Future<bool?> _confirm(String title, String body) => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _kCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: _kBorder),
          ),
          title: Text(title,
              style: const TextStyle(color: Colors.white, fontSize: 15)),
          content: Text(body,
              style:
                  const TextStyle(color: _kMuted, fontSize: 13, height: 1.4)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: _kMuted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kRed,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child:
                  const Text('Delete', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: _kCard,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg,
      body: StreamBuilder<QuerySnapshot>(
        stream: _db
            .collection('locations')
            .orderBy('order')
            .snapshots(),
        builder: (ctx, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(
                child: CircularProgressIndicator(color: _kBlue));
          }

          final docs = snap.data?.docs ?? [];

          return Column(
            children: [
              _buildHeader(docs.length),
              if (docs.isEmpty)
                Expanded(child: _buildEmpty())
              else
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    itemCount: docs.length,
                    itemBuilder: (ctx, i) {
                      final doc  = docs[i];
                      final data = doc.data() as Map<String, dynamic>;
                      return _buildFloorCard(
                          doc.id, data, i, docs.length);
                    },
                  ),
                ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addFloor,
        backgroundColor: _kBlue,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Add Floor',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _buildHeader(int total) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _kBorder)),
      ),
      child: Row(
        children: [
          const Icon(Icons.videocam_outlined, color: _kBlue, size: 20),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Camera Locations',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700)),
                Text(
                  'Manage floors and cameras used for monitoring',
                  style: TextStyle(color: _kMuted, fontSize: 11),
                ),
              ],
            ),
          ),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _kBlue.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _kBlue.withValues(alpha: 0.3)),
            ),
            child: Text(
              '$total ${total == 1 ? 'floor' : 'floors'}',
              style: const TextStyle(
                  color: _kBlue,
                  fontSize: 11,
                  fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFloorCard(
      String docId, Map<String, dynamic> data, int index, int total) {
    final floor   = data['name']    as String? ?? '';
    final order   = (data['order']  as num? ?? 0).toInt();
    final cameras = List<String>.from(data['cameras'] as List? ?? []);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        children: [
          // Floor header
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Row(
              children: [
                Container(
                  width: 34, height: 34,
                  decoration: BoxDecoration(
                    color: _kBlue.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _kBlue.withValues(alpha: 0.25)),
                  ),
                  child: const Icon(Icons.layers_outlined,
                      color: _kBlue, size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(floor,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w700)),
                      Text(
                        '${cameras.length} ${cameras.length == 1 ? 'camera' : 'cameras'}',
                        style:
                            const TextStyle(color: _kMuted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                // Reorder buttons
                _IconBtn(
                  icon: Icons.keyboard_arrow_up,
                  tooltip: 'Move up',
                  onTap: index > 0
                      ? () => _reorderFloor(docId, order, -1, total)
                      : null,
                ),
                _IconBtn(
                  icon: Icons.keyboard_arrow_down,
                  tooltip: 'Move down',
                  onTap: index < total - 1
                      ? () => _reorderFloor(docId, order, 1, total)
                      : null,
                ),
                _IconBtn(
                  icon: Icons.edit_outlined,
                  tooltip: 'Rename floor',
                  onTap: () => _renameFloor(docId, floor),
                ),
                _IconBtn(
                  icon: Icons.delete_outline,
                  tooltip: 'Delete floor',
                  color: _kRed.withValues(alpha: 0.7),
                  onTap: () => _deleteFloor(docId, floor),
                ),
              ],
            ),
          ),

          // Camera list
          if (cameras.isNotEmpty)
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFF21262D))),
              ),
              child: Column(
                children: List.generate(cameras.length, (ci) {
                  return _buildCameraRow(docId, cameras, ci);
                }),
              ),
            ),

          // Add camera button
          InkWell(
            onTap: () => _addCamera(docId, cameras),
            borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(12)),
            child: Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: _kGreen.withValues(alpha: 0.04),
                borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(12)),
                border: const Border(
                    top: BorderSide(color: Color(0xFF21262D))),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add, color: _kGreen, size: 14),
                  SizedBox(width: 6),
                  Text('Add Camera',
                      style: TextStyle(
                          color: _kGreen,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraRow(
      String docId, List<String> cameras, int ci) {
    final cam = cameras[ci];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
      decoration: BoxDecoration(
        border: ci < cameras.length - 1
            ? const Border(bottom: BorderSide(color: Color(0xFF21262D)))
            : null,
      ),
      child: Row(
        children: [
          const SizedBox(width: 42), // align with floor icon
          const Icon(Icons.videocam_outlined, color: _kDim, size: 14),
          const SizedBox(width: 8),
          Expanded(
            child: Text(cam,
                style: const TextStyle(color: _kMuted, fontSize: 13)),
          ),
          _IconBtn(
            icon: Icons.edit_outlined,
            tooltip: 'Rename',
            onTap: () => _renameCamera(docId, cameras, ci),
          ),
          _IconBtn(
            icon: Icons.remove_circle_outline,
            tooltip: 'Remove',
            color: _kRed.withValues(alpha: 0.6),
            onTap: () => _deleteCamera(docId, cameras, ci),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72, height: 72,
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _kBorder),
            ),
            child: const Icon(Icons.videocam_off_outlined,
                size: 36, color: _kDim),
          ),
          const SizedBox(height: 20),
          const Text('No floors configured',
              style: TextStyle(
                  color: _kMuted, fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          const Text(
            'Tap "Add Floor" to create your first floor\nand add cameras to it.',
            style: TextStyle(color: _kDim, fontSize: 12, height: 1.5),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

// ── Small icon button ─────────────────────────────────────────────────────────

class _IconBtn extends StatelessWidget {
  final IconData   icon;
  final String     tooltip;
  final VoidCallback? onTap;
  final Color      color;

  const _IconBtn({
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.color = _kDim,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon,
              size: 17,
              color: onTap != null ? color : color.withValues(alpha: 0.3)),
        ),
      ),
    );
  }
}
