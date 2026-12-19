import 'package:flutter/material.dart';

import 'app_state.dart';
import 'app_theme.dart';

class RoleSwitcherStrip extends StatelessWidget {
  const RoleSwitcherStrip({
    super.key,
    required this.session,
    required this.activeRole,
    required this.onSelected,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 6),
  });

  final RoleSession session;
  final AppRole activeRole;
  final ValueChanged<AppRole> onSelected;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final roles = session.availableRoles;
    if (roles.length <= 1) return const SizedBox.shrink();

    return Padding(
      padding: padding,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < roles.length; i++) ...[
              _RolePill(
                role: roles[i],
                selected: roles[i] == activeRole,
                onTap: () => onSelected(roles[i]),
              ),
              if (i < roles.length - 1) const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }
}

class _RolePill extends StatelessWidget {
  const _RolePill({
    required this.role,
    required this.selected,
    required this.onTap,
  });

  final AppRole role;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = role.color;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? accent.withValues(alpha: 0.16) : AppColors.card,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? accent : AppColors.border,
              width: selected ? 1.2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                role.icon,
                size: 15,
                color: selected ? accent : AppColors.textMuted,
              ),
              const SizedBox(width: 6),
              Text(
                role.shortLabel,
                style: TextStyle(
                  color: selected ? accent : AppColors.textPrimary,
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class RoleAccessDeniedView extends StatelessWidget {
  const RoleAccessDeniedView({
    super.key,
    required this.role,
    this.status,
    this.message,
    required this.onReturnToShop,
  });

  final AppRole role;
  final String? status;
  final String? message;
  final VoidCallback onReturnToShop;

  @override
  Widget build(BuildContext context) {
    final cleanStatus = (status ?? '').trim();
    final isPending = cleanStatus.toLowerCase() == 'pending';
    final statusColor = isPending ? AppColors.amber : AppColors.coral;
    final defaultMessage = isPending
        ? 'Your ${role.label.toLowerCase()} account is waiting for review. You can keep shopping in the meantime.'
        : 'You do not currently have active ${role.label.toLowerCase()} access. Contact support if this looks unexpected.';

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: statusColor.withValues(alpha: 0.4),
                  ),
                ),
                child: Icon(
                  isPending
                      ? Icons.hourglass_top_rounded
                      : Icons.lock_outline_rounded,
                  color: statusColor,
                  size: 28,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '${role.label} access unavailable',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (cleanStatus.isNotEmpty) ...[
                const SizedBox(height: 8),
                StatusPill(
                  label:
                      '${cleanStatus[0].toUpperCase()}${cleanStatus.substring(1)}',
                  color: statusColor,
                ),
              ],
              const SizedBox(height: 12),
              Text(
                message ?? defaultMessage,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onReturnToShop,
                  icon: const Icon(Icons.shopping_bag_outlined, size: 18),
                  label: const Text('Return to Shop'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
