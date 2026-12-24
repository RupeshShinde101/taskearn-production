import 'package:flutter/material.dart';

/// Cobalt & Fresh Midnight Navy Home dashboard for Garage & Vehicle Partners.
class GarageHomeDashboard extends StatefulWidget {
  final String garageName;
  final String ownerName;
  final String vehicleTypesLabel;
  final bool isVerified;
  final bool isOpen;
  final double earnings;
  final int tasksCount;
  final double rating;
  final int unreadNotifications;
  final ValueChanged<bool>? onToggleOpen;
  final VoidCallback onNotificationsTap;
  final VoidCallback onVehicleTasksTap;
  final VoidCallback onMyJobsTap;
  final VoidCallback onPayoutsTap;
  final VoidCallback onSettingsTap;

  const GarageHomeDashboard({
    super.key,
    required this.garageName,
    required this.ownerName,
    required this.vehicleTypesLabel,
    required this.isVerified,
    required this.isOpen,
    required this.earnings,
    required this.tasksCount,
    required this.rating,
    this.unreadNotifications = 0,
    this.onToggleOpen,
    required this.onNotificationsTap,
    required this.onVehicleTasksTap,
    required this.onMyJobsTap,
    required this.onPayoutsTap,
    required this.onSettingsTap,
  });

  @override
  State<GarageHomeDashboard> createState() => _GarageHomeDashboardState();
}

class _GarageHomeDashboardState extends State<GarageHomeDashboard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            // 1. Cobalt Hero Band
            Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(20, topPad + 14, 20, 62),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          'Garage & Vehicle Services',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFDBEAFE),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Material(
                            color: const Color(0xFF0F1E3D).withValues(alpha: 0.45),
                            shape: const CircleBorder(),
                            child: InkWell(
                              onTap: widget.onNotificationsTap,
                              customBorder: const CircleBorder(),
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.24),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.notifications_none_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                          if (widget.unreadNotifications > 0)
                            Positioned(
                              top: -3,
                              right: -3,
                              child: IgnorePointer(
                                child: Container(
                                  constraints: const BoxConstraints(
                                      minWidth: 18, minHeight: 18),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEF4444),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color: Colors.white, width: 1.5),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    widget.unreadNotifications > 99
                                        ? '99+'
                                        : '${widget.unreadNotifications}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      height: 1.1,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          widget.garageName.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            letterSpacing: -0.6,
                            height: 1.1,
                          ),
                        ),
                      ),
                      if (widget.isVerified) ...[
                        const SizedBox(width: 10),
                        Container(
                          width: 26,
                          height: 26,
                          decoration: const BoxDecoration(
                            color: Color(0xFF10B981),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${widget.ownerName} • ${widget.isVerified ? "Verified" : "Pending Verification"}',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    widget.vehicleTypesLabel,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFBFDBFE),
                    ),
                  ),
                ],
              ),
            ),

            // 2. Overlapping Crisp White Status & KPI Card
            Padding(
              padding: EdgeInsets.fromLTRB(16, topPad + 160, 16, 0),
              child: Container(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: const Color(0xFFDBEAFE),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                      blurRadius: 22,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            AnimatedBuilder(
                              animation: _pulseCtrl,
                              builder: (_, __) {
                                final glow = 0.2 + (_pulseCtrl.value * 0.28);
                                return Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: widget.isOpen
                                        ? const Color(0xFF10B981)
                                        : const Color(0xFF94A3B8),
                                    shape: BoxShape.circle,
                                    boxShadow: widget.isOpen
                                        ? [
                                            BoxShadow(
                                              color: const Color(0xFF10B981)
                                                  .withValues(alpha: glow),
                                              blurRadius: 8,
                                              spreadRadius: 3,
                                            ),
                                          ]
                                        : null,
                                  ),
                                );
                              },
                            ),
                            const SizedBox(width: 10),
                            Text(
                              widget.isOpen
                                  ? 'Shop is open'
                                  : 'Shop is closed',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        ),
                        Switch(
                          value: widget.isOpen,
                          activeThumbColor: Colors.white,
                          activeTrackColor: const Color(0xFF10B981),
                          inactiveThumbColor: Colors.white,
                          inactiveTrackColor: const Color(0xFFCBD5E1),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onChanged: widget.onToggleOpen,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Divider(
                      height: 1,
                      color: Color(0xFFE2E8F0),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _KpiItem(
                            value: '₹${widget.earnings.toStringAsFixed(0)}',
                            label: 'Net Earnings',
                          ),
                        ),
                        Expanded(
                          child: _KpiItem(
                            value: '${widget.tasksCount}',
                            label: 'Tasks',
                          ),
                        ),
                        Expanded(
                          child: _KpiItem(
                            value: '${widget.rating.toStringAsFixed(1)} ★',
                            label: 'Rating',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),

        // 3. 2x2 Action Grid
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _GarageActionTile(
                      icon: Icons.assignment_turned_in_rounded,
                      title: 'Vehicle tasks',
                      subtitle: 'Live jobs for your garage',
                      isPrimary: true,
                      onTap: widget.onVehicleTasksTap,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _GarageActionTile(
                      icon: Icons.work_history_rounded,
                      title: 'My jobs',
                      subtitle: 'Active & past bookings',
                      onTap: widget.onMyJobsTap,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _GarageActionTile(
                      icon: Icons.account_balance_wallet_rounded,
                      title: 'Service payouts',
                      subtitle: 'Money to your account',
                      onTap: widget.onPayoutsTap,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _GarageActionTile(
                      icon: Icons.tune_rounded,
                      title: 'Account settings',
                      subtitle: 'Garage & profile',
                      onTap: widget.onSettingsTap,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _KpiItem extends StatelessWidget {
  final String value;
  final String label;
  const _KpiItem({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0F172A),
              letterSpacing: -0.3,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Color(0xFF64748B),
          ),
        ),
      ],
    );
  }
}

class _GarageActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool isPrimary;
  final VoidCallback onTap;

  const _GarageActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.isPrimary = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: isPrimary
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFEFF6FF), Color(0xFFDBEAFE)],
                  )
                : null,
            color: isPrimary ? null : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isPrimary
                  ? const Color(0xFF93C5FD)
                  : const Color(0xFFE2E8F0),
              width: isPrimary ? 1.3 : 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: (isPrimary
                        ? const Color(0xFF2563EB)
                        : const Color(0xFF0F172A))
                    .withValues(alpha: isPrimary ? 0.10 : 0.04),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: isPrimary
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  color: isPrimary ? Colors.white : const Color(0xFF2563EB),
                  size: 20,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: isPrimary
                      ? const Color(0xFF1E3A8A)
                      : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: isPrimary
                      ? const Color(0xFF1D4ED8)
                      : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
