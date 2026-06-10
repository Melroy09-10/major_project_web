import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/app_user.dart';
import '../services/auth_service.dart';
import 'login_screen.dart';
import 'manage_guards_screen.dart';
import 'alerts_history_screen.dart';
import 'evidence_management_screen.dart';
import 'live_camera_screen.dart';
import 'threat_reports_screen.dart';
import 'camera_management_screen.dart';
import 'video_detection_screen.dart';

const _kBlue = Color(0xFF2979FF);

class AdminDashboard extends StatefulWidget {
  final AppUser user;
  const AdminDashboard({super.key, required this.user});

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  int _selectedIndex = 0;

  static const _navItems = [
    _NavItem(icon: Icons.videocam_outlined,        label: 'Live Camera Feed'),
    _NavItem(icon: Icons.video_file_outlined,       label: 'Video Detection'),
    _NavItem(icon: Icons.history_outlined,          label: 'Alerts History'),
    _NavItem(icon: Icons.assessment_outlined,       label: 'Threat Level Reports'),
    _NavItem(icon: Icons.badge_outlined,            label: 'Manage Security Guards'),
    _NavItem(icon: Icons.photo_library_outlined,    label: 'Evidence Management'),
    _NavItem(icon: Icons.camera_indoor_outlined,    label: 'Manage Cameras'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      appBar: AppBar(
        backgroundColor: const Color(0xFF161B22),
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          _navItems[_selectedIndex].label,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 17,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: const Color(0xFF30363D)),
        ),
      ),
      drawer: _buildDrawer(context),
      // IndexedStack keeps every screen mounted at all times.
      // Switching tabs only changes which child is visible — no
      // dispose/remount cycle, no widget-lifecycle race conditions.
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          const LiveCameraScreen(),
          const VideoDetectionScreen(),
          const AlertsHistoryScreen(),
          const ThreatReportsScreen(),
          ManageGuardsScreen(adminUser: widget.user),
          const EvidenceManagementScreen(),
          const CameraManagementScreen(),
        ],
      ),
    );
  }

  Widget _buildDrawer(BuildContext context) {
    return Drawer(
      backgroundColor: const Color(0xFF161B22),
      child: Column(
        children: [
          _buildDrawerHeader(),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('alerts')
                  .snapshots(),
              builder: (ctx, snap) {
                final docs = snap.data?.docs ?? [];
                final evidenceCount = docs.where((d) {
                  final path =
                      (d.data() as Map)['imagePath'] as String? ?? '';
                  return path.trim().isNotEmpty;
                }).length;
                return ListView(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  children: _navItems
                      .asMap()
                      .entries
                      .map((e) => _buildNavTile(
                            context, e.key, e.value,
                            badge: e.key == 5 && evidenceCount > 0
                                ? evidenceCount
                                : null,
                          ))
                      .toList(),
                );
              },
            ),
          ),
          _buildLogoutTile(context),
        ],
      ),
    );
  }

  Widget _buildDrawerHeader() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 56, 20, 24),
      decoration: const BoxDecoration(
        color: Color(0xFF0D1117),
        border: Border(bottom: BorderSide(color: Color(0xFF30363D))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: const Color(0xFF0D2137),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kBlue, width: 1.5),
            ),
            child: const Icon(
              Icons.admin_panel_settings,
              color: _kBlue,
              size: 28,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Administrator',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.user.email,
            style: const TextStyle(color: Color(0xFF8B949E), fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildNavTile(BuildContext context, int index, _NavItem item,
      {int? badge}) {
    final isSelected = _selectedIndex == index;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        color: isSelected
            ? _kBlue.withValues(alpha: 0.1)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        border: isSelected
            ? Border.all(color: _kBlue.withValues(alpha: 0.35))
            : null,
      ),
      child: ListTile(
        leading: Icon(
          item.icon,
          color: isSelected ? _kBlue : const Color(0xFF8B949E),
          size: 22,
        ),
        title: Text(
          item.label,
          style: TextStyle(
            color: isSelected ? Colors.white : const Color(0xFF8B949E),
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
            fontSize: 14,
          ),
        ),
        trailing: badge != null
            ? Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: _kBlue.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: _kBlue.withValues(alpha: 0.4)),
                ),
                child: Text(
                  '$badge',
                  style: const TextStyle(
                      color: _kBlue,
                      fontSize: 10,
                      fontWeight: FontWeight.bold),
                ),
              )
            : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        onTap: () {
          setState(() => _selectedIndex = index);
          Navigator.pop(context);
        },
      ),
    );
  }

  Widget _buildLogoutTile(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFF30363D))),
      ),
      child: ListTile(
        leading: const Icon(Icons.logout, color: Color(0xFF8B949E), size: 22),
        title: const Text(
          'Logout',
          style: TextStyle(color: Color(0xFF8B949E), fontWeight: FontWeight.w500),
        ),
        onTap: () async {
          Navigator.pop(context);
          await AuthService().signOut();
          if (context.mounted) {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const LoginScreen()),
            );
          }
        },
      ),
    );
  }
}

class _NavItem {
  final IconData icon;
  final String label;
  const _NavItem({required this.icon, required this.label});
}

