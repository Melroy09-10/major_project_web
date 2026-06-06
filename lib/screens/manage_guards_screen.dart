import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import '../models/app_user.dart';

const _kBlue = Color(0xFF2979FF);
const _kBlueDark = Color(0xFF0D2137);

class ManageGuardsScreen extends StatefulWidget {
  final AppUser adminUser;
  const ManageGuardsScreen({super.key, required this.adminUser});

  @override
  State<ManageGuardsScreen> createState() => _ManageGuardsScreenState();
}

class _ManageGuardsScreenState extends State<ManageGuardsScreen> {
  final _firestore = FirebaseFirestore.instance;
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(
      () => setState(
        () => _searchQuery = _searchCtrl.text.toLowerCase().trim(),
      ),
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  // ── Firebase ops ────────────────────────────────────────────────────────────

  Future<void> _createGuard({
    required String email,
    required String password,
    required String name,
  }) async {
    FirebaseApp? secondaryApp;
    try {
      secondaryApp = await Firebase.initializeApp(
        name: 'guard_create_${DateTime.now().millisecondsSinceEpoch}',
        options: Firebase.app().options,
      );
      final secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);
      final cred = await secondaryAuth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      await _firestore.collection('users').doc(cred.user!.uid).set({
        'email': email,
        'name': name,
        'role': 'security_guard',
        'isActive': true,
        'location': '',
        'createdAt': FieldValue.serverTimestamp(),
      });
    } finally {
      await secondaryApp?.delete();
    }
  }

  Future<void> _toggleStatus(String uid, bool current) async {
    await _firestore.collection('users').doc(uid).update({'isActive': !current});
    if (mounted) {
      _showSnack(current ? 'Guard set to Inactive' : 'Guard set to Active');
    }
  }

  Future<void> _editName(String uid, String current) async {
    final ctrl = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => _SimpleInputDialog(
        title: 'Edit Name',
        icon: Icons.person_outline,
        ctrl: ctrl,
        hint: 'Full Name',
        actionLabel: 'Save',
      ),
    );
    if (result != null && result.isNotEmpty && result != current) {
      await _firestore.collection('users').doc(uid).update({'name': result});
      if (mounted) _showSnack('Name updated');
    }
  }

  Future<void> _deleteGuard(String uid, String email) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF30363D)),
        ),
        title: const Text('Remove Guard',
            style: TextStyle(color: Colors.white, fontSize: 17)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kBlueDark,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kBlue.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, color: _kBlue, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Also remove $email from Firebase Authentication in the Firebase Console.',
                      style: const TextStyle(
                          color: Color(0xFF8B949E), fontSize: 12, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text('Remove this guard from the system?',
                style: TextStyle(color: Color(0xFF8B949E), fontSize: 13)),
          ],
        ),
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
            child: const Text('Remove', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _firestore.collection('users').doc(uid).delete();
      if (mounted) _showSnack('Guard removed');
    }
  }

  void _openLocationPicker(String uid, String currentLocation) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _LocationPickerSheet(
        currentLocation: currentLocation,
        onSelect: (location) async {
          await _firestore
              .collection('users')
              .doc(uid)
              .update({'location': location});
          if (mounted) _showSnack('Location updated');
        },
      ),
    );
  }

  void _showAddGuardDialog() {
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AddGuardDialog(
        formKey: formKey,
        emailCtrl: emailCtrl,
        passCtrl: passCtrl,
        nameCtrl: nameCtrl,
        onAdd: (email, password, name) async {
          await _createGuard(email: email, password: password, name: name);
          if (mounted) _showSnack('Guard added — tap location chip to assign');
        },
      ),
    );
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        backgroundColor: const Color(0xFF1C2333),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  List<QueryDocumentSnapshot> _filtered(List<QueryDocumentSnapshot> docs) {
    if (_searchQuery.isEmpty) return docs;
    return docs.where((doc) {
      final d = doc.data() as Map<String, dynamic>;
      final name = (d['name'] as String? ?? '').toLowerCase();
      final email = (d['email'] as String? ?? '').toLowerCase();
      final loc = (d['location'] as String? ?? '').toLowerCase();
      return name.contains(_searchQuery) ||
          email.contains(_searchQuery) ||
          loc.contains(_searchQuery);
    }).toList();
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddGuardDialog,
        backgroundColor: _kBlue,
        icon: const Icon(Icons.person_add_outlined, color: Colors.white),
        label: const Text('Add Guard',
            style:
                TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: _firestore
            .collection('users')
            .where('role', isEqualTo: 'security_guard')
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
                child: CircularProgressIndicator(color: _kBlue));
          }
          if (snapshot.hasError) {
            return const Center(
              child: Text('Error loading guards',
                  style: TextStyle(color: Color(0xFF8B949E))),
            );
          }

          final allDocs = snapshot.data?.docs ?? [];
          if (allDocs.isEmpty) return _buildEmptyState();

          final activeCount = allDocs
              .where((d) =>
                  (d.data() as Map<String, dynamic>)['isActive'] != false)
              .length;
          final visibleDocs = _filtered(allDocs);

          return Column(
            children: [
              _buildStatsRow(
                  allDocs.length, activeCount, allDocs.length - activeCount),
              _buildSearchBar(),
              if (visibleDocs.isEmpty)
                Expanded(child: _buildNoResults())
              else
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                    itemCount: visibleDocs.length,
                    itemBuilder: (ctx, i) {
                      final doc = visibleDocs[i];
                      final data = doc.data() as Map<String, dynamic>;
                      final isActive = data['isActive'] as bool? ?? true;
                      return _GuardCard(
                        uid: doc.id,
                        email: data['email'] as String? ?? '',
                        name: data['name'] as String? ?? '',
                        location: data['location'] as String? ?? '',
                        createdAt: data['createdAt'] as Timestamp?,
                        isActive: isActive,
                        onDelete: () =>
                            _deleteGuard(doc.id, data['email'] as String? ?? ''),
                        onToggleStatus: () => _toggleStatus(doc.id, isActive),
                        onEditName: () =>
                            _editName(doc.id, data['name'] as String? ?? ''),
                        onEditLocation: () => _openLocationPicker(
                            doc.id, data['location'] as String? ?? ''),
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

  Widget _buildStatsRow(int total, int active, int inactive) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Row(
        children: [
          _StatBox(label: 'Total', value: total, color: _kBlue),
          const SizedBox(width: 10),
          _StatBox(label: 'Active', value: active, color: const Color(0xFF3FB950)),
          const SizedBox(width: 10),
          _StatBox(
              label: 'Inactive', value: inactive, color: const Color(0xFF8B949E)),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: TextField(
        controller: _searchCtrl,
        style: const TextStyle(color: Colors.white, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search by name, email or location...',
          hintStyle: const TextStyle(color: Color(0xFF484F58), fontSize: 13),
          prefixIcon:
              const Icon(Icons.search, color: Color(0xFF8B949E), size: 20),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon:
                      const Icon(Icons.clear, color: Color(0xFF8B949E), size: 18),
                  onPressed: _searchCtrl.clear,
                )
              : null,
          filled: true,
          fillColor: const Color(0xFF161B22),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
            child: const Icon(Icons.badge_outlined,
                size: 40, color: Color(0xFF484F58)),
          ),
          const SizedBox(height: 20),
          const Text('No guards added yet',
              style: TextStyle(
                  color: Color(0xFF8B949E),
                  fontSize: 16,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          const Text('Tap "Add Guard" to register a security guard',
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
          Text('No results for "$_searchQuery"',
              style: const TextStyle(color: Color(0xFF8B949E), fontSize: 14)),
        ],
      ),
    );
  }
}

// ── Location Picker Bottom Sheet ──────────────────────────────────────────────

class _LocationPickerSheet extends StatefulWidget {
  final String currentLocation;
  final Future<void> Function(String location) onSelect;

  const _LocationPickerSheet({
    required this.currentLocation,
    required this.onSelect,
  });

  @override
  State<_LocationPickerSheet> createState() => _LocationPickerSheetState();
}

class _LocationPickerSheetState extends State<_LocationPickerSheet> {
  final _firestore = FirebaseFirestore.instance;
  late String _selected;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.currentLocation;
  }

  Future<void> _addFloor() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => _SimpleInputDialog(
        title: 'Add Floor',
        icon: Icons.layers_outlined,
        ctrl: ctrl,
        hint: 'e.g. Floor 1, Ground Floor',
        actionLabel: 'Add',
      ),
    );
    if (name != null && name.isNotEmpty) {
      await _firestore.collection('locations').add({
        'name': name,
        'cameras': <String>[],
        'order': DateTime.now().millisecondsSinceEpoch,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
  }

  Future<void> _addCamera(
      String floorId, String floorName, List<String> existing) async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => _SimpleInputDialog(
        title: 'Add Camera to $floorName',
        icon: Icons.videocam_outlined,
        ctrl: ctrl,
        hint: 'e.g. Camera 1, Entrance Cam',
        actionLabel: 'Add',
      ),
    );
    if (name != null && name.isNotEmpty) {
      await _firestore.collection('locations').doc(floorId).update({
        'cameras': [...existing, name],
      });
    }
  }

  Future<void> _deleteFloor(String floorId, String floorName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF30363D)),
        ),
        title: const Text('Delete Floor',
            style: TextStyle(color: Colors.white, fontSize: 16)),
        content: Text('Delete "$floorName" and all its cameras?',
            style: const TextStyle(color: Color(0xFF8B949E), fontSize: 13)),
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
            child:
                const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _firestore.collection('locations').doc(floorId).delete();
      if (_selected.startsWith(floorName)) {
        setState(() => _selected = '');
      }
    }
  }

  Future<void> _deleteCamera(
      String floorId, List<String> cameras, String camera) async {
    final updated = cameras.where((c) => c != camera).toList();
    await _firestore
        .collection('locations')
        .doc(floorId)
        .update({'cameras': updated});
    final loc = _selected;
    if (loc.endsWith(camera)) {
      setState(() => _selected = '');
    }
  }

  Future<void> _confirm() async {
    setState(() => _saving = true);
    try {
      await widget.onSelect(_selected);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      builder: (ctx, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF161B22),
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          border: Border(top: BorderSide(color: Color(0xFF30363D))),
        ),
        child: Column(
          children: [
            // Handle
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10, bottom: 4),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFF30363D),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            // Header
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.location_on_outlined,
                      color: _kBlue, size: 22),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Assign Location',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (_selected.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _kBlueDark,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: _kBlue.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        _selected,
                        style: const TextStyle(
                            color: Color(0xFF82B1FF),
                            fontSize: 11,
                            fontWeight: FontWeight.w500),
                      ),
                    ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: _saving ? null : _confirm,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kBlue,
                      disabledBackgroundColor: const Color(0xFF0D2463),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Text('Done',
                            style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
            const Divider(color: Color(0xFF30363D), height: 1),
            // List
            Expanded(
              child: StreamBuilder<QuerySnapshot>(
                stream: _firestore
                    .collection('locations')
                    .orderBy('order')
                    .snapshots(),
                builder: (ctx, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(
                        child: CircularProgressIndicator(color: _kBlue));
                  }

                  final docs = snapshot.data?.docs ?? [];

                  return ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                    children: [
                      // Unassigned option
                      _buildUnassignedTile(),
                      if (docs.isEmpty) ...[
                        const SizedBox(height: 32),
                        Center(
                          child: Column(
                            children: [
                              const Icon(Icons.layers_outlined,
                                  size: 40, color: Color(0xFF484F58)),
                              const SizedBox(height: 12),
                              const Text('No floors added yet',
                                  style: TextStyle(
                                      color: Color(0xFF8B949E),
                                      fontSize: 14)),
                              const SizedBox(height: 4),
                              const Text(
                                  'Use "Add Floor" below to create one',
                                  style: TextStyle(
                                      color: Color(0xFF484F58),
                                      fontSize: 12)),
                            ],
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 8),
                        ...docs.map((doc) {
                          final data = doc.data() as Map<String, dynamic>;
                          final floorName = data['name'] as String? ?? '';
                          final cameras =
                              List<String>.from(data['cameras'] as List? ?? []);
                          return _buildFloorTile(
                              doc.id, floorName, cameras);
                        }),
                      ],
                      const SizedBox(height: 16),
                      // Add Floor button
                      OutlinedButton.icon(
                        onPressed: _addFloor,
                        icon: const Icon(Icons.add, color: _kBlue, size: 18),
                        label: const Text('Add Floor',
                            style: TextStyle(color: _kBlue)),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: _kBlue),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnassignedTile() {
    final isSelected = _selected.isEmpty || _selected == 'Unassigned';
    return GestureDetector(
      onTap: () => setState(() => _selected = ''),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color:
              isSelected ? _kBlue.withValues(alpha: 0.1) : const Color(0xFF0D1117),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? _kBlue.withValues(alpha: 0.5)
                : const Color(0xFF30363D),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.location_off_outlined,
                size: 18,
                color: isSelected ? _kBlue : const Color(0xFF8B949E)),
            const SizedBox(width: 12),
            Text('Unassigned',
                style: TextStyle(
                    color: isSelected ? Colors.white : const Color(0xFF8B949E),
                    fontSize: 14,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal)),
            const Spacer(),
            if (isSelected)
              const Icon(Icons.check_circle, color: _kBlue, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _buildFloorTile(
      String floorId, String floorName, List<String> cameras) {
    final hasSelection =
        _selected.startsWith('$floorName - ') || _selected == floorName;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1117),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasSelection
              ? _kBlue.withValues(alpha: 0.4)
              : const Color(0xFF30363D),
        ),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding:
              const EdgeInsets.fromLTRB(14, 0, 14, 10),
          collapsedIconColor: const Color(0xFF8B949E),
          iconColor: _kBlue,
          initiallyExpanded: hasSelection,
          leading: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: hasSelection
                  ? _kBlueDark
                  : const Color(0xFF161B22),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: hasSelection
                    ? _kBlue.withValues(alpha: 0.4)
                    : const Color(0xFF30363D),
              ),
            ),
            child: Icon(Icons.layers_outlined,
                size: 18,
                color: hasSelection ? _kBlue : const Color(0xFF8B949E)),
          ),
          title: Text(
            floorName,
            style: TextStyle(
              color: hasSelection ? Colors.white : const Color(0xFFCDD9E5),
              fontWeight:
                  hasSelection ? FontWeight.w600 : FontWeight.normal,
              fontSize: 15,
            ),
          ),
          subtitle: Text(
            '${cameras.length} camera${cameras.length == 1 ? '' : 's'}',
            style: const TextStyle(
                color: Color(0xFF8B949E), fontSize: 11),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasSelection)
                const Icon(Icons.check_circle, color: _kBlue, size: 16),
              const SizedBox(width: 4),
              GestureDetector(
                onTap: () => _deleteFloor(floorId, floorName),
                child: const Icon(Icons.delete_outline,
                    color: Color(0xFF484F58), size: 18),
              ),
              const SizedBox(width: 8),
            ],
          ),
          children: [
            if (cameras.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('No cameras yet — add one below',
                    style: TextStyle(
                        color: Color(0xFF484F58), fontSize: 12)),
              )
            else
              ...cameras.map(
                (cam) => _buildCameraTile(floorId, floorName, cameras, cam),
              ),
            const SizedBox(height: 8),
            // Add camera button
            OutlinedButton.icon(
              onPressed: () => _addCamera(floorId, floorName, cameras),
              icon: const Icon(Icons.add, color: _kBlue, size: 16),
              label: const Text('Add Camera',
                  style: TextStyle(color: _kBlue, fontSize: 13)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: _kBlue.withValues(alpha: 0.5)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                minimumSize: const Size(double.infinity, 36),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraTile(
      String floorId, String floorName, List<String> cameras, String camera) {
    final locKey = '$floorName - $camera';
    final isSelected = _selected == locKey;

    return GestureDetector(
      onTap: () => setState(() => _selected = locKey),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color:
              isSelected ? _kBlue.withValues(alpha: 0.12) : const Color(0xFF161B22),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? _kBlue.withValues(alpha: 0.5)
                : const Color(0xFF30363D),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.videocam_outlined,
                size: 16,
                color: isSelected ? _kBlue : const Color(0xFF8B949E)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                camera,
                style: TextStyle(
                  color:
                      isSelected ? Colors.white : const Color(0xFF8B949E),
                  fontSize: 13,
                  fontWeight:
                      isSelected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            if (isSelected)
              const Icon(Icons.check_circle, color: _kBlue, size: 16)
            else
              GestureDetector(
                onTap: () => _deleteCamera(floorId, cameras, camera),
                child: const Icon(Icons.remove_circle_outline,
                    color: Color(0xFF484F58), size: 16),
              ),
          ],
        ),
      ),
    );
  }
}

// ── Shared simple input dialog ────────────────────────────────────────────────

class _SimpleInputDialog extends StatelessWidget {
  final String title;
  final IconData icon;
  final TextEditingController ctrl;
  final String hint;
  final String actionLabel;

  const _SimpleInputDialog({
    required this.title,
    required this.icon,
    required this.ctrl,
    required this.hint,
    required this.actionLabel,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF30363D)),
      ),
      title: Row(
        children: [
          Icon(icon, color: _kBlue, size: 20),
          const SizedBox(width: 10),
          Text(title,
              style: const TextStyle(color: Colors.white, fontSize: 17)),
        ],
      ),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        style: const TextStyle(color: Colors.white),
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle:
              const TextStyle(color: Color(0xFF484F58), fontSize: 13),
          filled: true,
          fillColor: const Color(0xFF0D1117),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFF30363D)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFF30363D)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _kBlue, width: 1.5),
          ),
        ),
        onSubmitted: (v) {
          if (v.trim().isNotEmpty) Navigator.pop(context, v.trim());
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel',
              style: TextStyle(color: Color(0xFF8B949E))),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: _kBlue,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8)),
          ),
          onPressed: () {
            final v = ctrl.text.trim();
            if (v.isNotEmpty) Navigator.pop(context, v);
          },
          child: Text(actionLabel,
              style: const TextStyle(color: Colors.white)),
        ),
      ],
    );
  }
}

// ── Add Guard Dialog ──────────────────────────────────────────────────────────

class _AddGuardDialog extends StatefulWidget {
  final GlobalKey<FormState> formKey;
  final TextEditingController emailCtrl;
  final TextEditingController passCtrl;
  final TextEditingController nameCtrl;
  final Future<void> Function(String email, String password, String name) onAdd;

  const _AddGuardDialog({
    required this.formKey,
    required this.emailCtrl,
    required this.passCtrl,
    required this.nameCtrl,
    required this.onAdd,
  });

  @override
  State<_AddGuardDialog> createState() => _AddGuardDialogState();
}

class _AddGuardDialogState extends State<_AddGuardDialog> {
  bool _loading = false;
  bool _obscure = true;
  String? _error;

  String _parseError(String raw) {
    if (raw.contains('email-already-in-use')) {
      return 'This email is already registered.';
    }
    if (raw.contains('invalid-email')) { return 'Invalid email address.'; }
    if (raw.contains('weak-password')) {
      return 'Password is too weak (min 6 chars).';
    }
    if (raw.contains('network-request-failed')) {
      return 'No internet connection.';
    }
    final match = RegExp(r'\] (.+)').firstMatch(raw);
    return match?.group(1) ?? 'Failed to add guard. Try again.';
  }

  InputDecoration _inputDecor(String hint, IconData icon) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: Color(0xFF484F58), fontSize: 13),
      prefixIcon: Icon(icon, color: const Color(0xFF8B949E), size: 18),
      filled: true,
      fillColor: const Color(0xFF0D1117),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFF30363D)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFF30363D)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _kBlue, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFF82B1FF)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _kBlue, width: 1.5),
      ),
      errorStyle: const TextStyle(color: Color(0xFF82B1FF), fontSize: 11),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF30363D)),
      ),
      title: const Row(
        children: [
          Icon(Icons.person_add_outlined, color: _kBlue, size: 22),
          SizedBox(width: 10),
          Text('Add Security Guard',
              style: TextStyle(color: Colors.white, fontSize: 17)),
        ],
      ),
      content: SizedBox(
        width: 340,
        child: Form(
          key: widget.formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: widget.nameCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: _inputDecor('Full Name', Icons.person_outline),
                textCapitalization: TextCapitalization.words,
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Name is required' : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: widget.emailCtrl,
                keyboardType: TextInputType.emailAddress,
                style: const TextStyle(color: Colors.white),
                decoration:
                    _inputDecor('Email Address', Icons.email_outlined),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) {
                    return 'Email is required';
                  }
                  if (!v.contains('@')) { return 'Enter a valid email'; }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: widget.passCtrl,
                obscureText: _obscure,
                style: const TextStyle(color: Colors.white),
                decoration: _inputDecor('Password', Icons.lock_outline).copyWith(
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscure ? Icons.visibility_off : Icons.visibility,
                      color: const Color(0xFF8B949E),
                      size: 18,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                validator: (v) {
                  if (v == null || v.isEmpty) { return 'Password is required'; }
                  if (v.length < 6) { return 'Minimum 6 characters'; }
                  return null;
                },
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _kBlueDark,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _kBlue.withValues(alpha: 0.3)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline, color: _kBlue, size: 15),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Location can be assigned after adding the guard.',
                        style: TextStyle(
                            color: Color(0xFF82B1FF), fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _kBlueDark,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _kBlue.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline,
                          color: Color(0xFF82B1FF), size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_error!,
                            style: const TextStyle(
                                color: Color(0xFF82B1FF), fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.pop(context),
          child: const Text('Cancel',
              style: TextStyle(color: Color(0xFF8B949E))),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: _kBlue,
            disabledBackgroundColor: const Color(0xFF0D2463),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8)),
            padding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          ),
          onPressed: _loading
              ? null
              : () async {
                  if (!widget.formKey.currentState!.validate()) return;
                  setState(() {
                    _loading = true;
                    _error = null;
                  });
                  try {
                    await widget.onAdd(
                      widget.emailCtrl.text.trim(),
                      widget.passCtrl.text.trim(),
                      widget.nameCtrl.text.trim(),
                    );
                    if (context.mounted) Navigator.pop(context);
                  } catch (e) {
                    setState(() {
                      _error = _parseError(e.toString());
                      _loading = false;
                    });
                  }
                },
          child: _loading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : const Text('Add Guard',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}

// ── Guard Card ────────────────────────────────────────────────────────────────

class _GuardCard extends StatelessWidget {
  final String uid;
  final String email;
  final String name;
  final String location;
  final Timestamp? createdAt;
  final bool isActive;
  final VoidCallback onDelete;
  final VoidCallback onToggleStatus;
  final VoidCallback onEditName;
  final VoidCallback onEditLocation;

  const _GuardCard({
    required this.uid,
    required this.email,
    required this.name,
    required this.location,
    required this.createdAt,
    required this.isActive,
    required this.onDelete,
    required this.onToggleStatus,
    required this.onEditName,
    required this.onEditLocation,
  });

  String _formatDate(Timestamp? ts) {
    if (ts == null) return 'Recently added';
    final dt = ts.toDate();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return 'Added ${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final statusColor =
        isActive ? const Color(0xFF3FB950) : const Color(0xFF8B949E);
    final hasLocation = location.isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isActive ? const Color(0xFF30363D) : const Color(0xFF21262D),
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Avatar with status dot
                Stack(
                  children: [
                    Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: isActive ? _kBlueDark : const Color(0xFF161B22),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isActive
                              ? _kBlue.withValues(alpha: 0.35)
                              : const Color(0xFF30363D),
                        ),
                      ),
                      child: Icon(Icons.shield_outlined,
                          color: isActive ? _kBlue : const Color(0xFF484F58),
                          size: 26),
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: statusColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: const Color(0xFF161B22), width: 2),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              name.isNotEmpty ? name : email.split('@').first,
                              style: TextStyle(
                                color: isActive
                                    ? Colors.white
                                    : const Color(0xFF8B949E),
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: onEditName,
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.edit_outlined,
                                  color: Color(0xFF484F58), size: 15),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(email,
                          style: const TextStyle(
                              color: Color(0xFF8B949E), fontSize: 12)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _Badge(label: 'Security Guard', color: _kBlue),
                          _Badge(
                              label: isActive ? 'Active' : 'Inactive',
                              color: statusColor),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Location chip
                      GestureDetector(
                        onTap: onEditLocation,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: hasLocation
                                ? _kBlueDark
                                : const Color(0xFF0D1117),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: hasLocation
                                  ? _kBlue.withValues(alpha: 0.3)
                                  : const Color(0xFF30363D),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                hasLocation
                                    ? Icons.videocam_outlined
                                    : Icons.location_off_outlined,
                                size: 13,
                                color: hasLocation
                                    ? _kBlue
                                    : const Color(0xFF484F58),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                hasLocation ? location : 'Tap to assign location',
                                style: TextStyle(
                                  color: hasLocation
                                      ? const Color(0xFF82B1FF)
                                      : const Color(0xFF484F58),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.edit_outlined,
                                  size: 11, color: Color(0xFF484F58)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Bottom bar
          Container(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Color(0xFF21262D))),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                const Icon(Icons.calendar_today_outlined,
                    size: 12, color: Color(0xFF484F58)),
                const SizedBox(width: 5),
                Text(_formatDate(createdAt),
                    style: const TextStyle(
                        color: Color(0xFF484F58), fontSize: 11)),
                const Spacer(),
                TextButton.icon(
                  onPressed: onToggleStatus,
                  icon: Icon(
                    isActive
                        ? Icons.toggle_on_outlined
                        : Icons.toggle_off_outlined,
                    size: 16,
                    color: statusColor,
                  ),
                  label: Text(
                    isActive ? 'Set Inactive' : 'Set Active',
                    style: TextStyle(color: statusColor, fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.delete_outline,
                      color: Color(0xFF8B949E), size: 18),
                  onPressed: onDelete,
                  tooltip: 'Remove guard',
                  constraints:
                      const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Stat box ──────────────────────────────────────────────────────────────────

class _StatBox extends StatelessWidget {
  final String label;
  final int value;
  final Color color;
  const _StatBox({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF161B22),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF30363D)),
        ),
        child: Column(
          children: [
            Text('$value',
                style: TextStyle(
                    color: color, fontSize: 24, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(label,
                style: const TextStyle(
                    color: Color(0xFF8B949E), fontSize: 11)),
          ],
        ),
      ),
    );
  }
}

// ── Badge ─────────────────────────────────────────────────────────────────────

class _Badge extends StatelessWidget {
  final String label;
  final Color color;
  const _Badge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 10, fontWeight: FontWeight.w600)),
    );
  }
}
