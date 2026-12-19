import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  static const Color bg = Color(0xff0e1110);
  static const Color surface = Color(0xff141816);
  static const Color card = Color(0xff1b211e);
  static const Color cardElevated = Color(0xff232b27);
  static const Color border = Color(0xff2a332e);
  static const Color lime = Color(0xffd6ff3f);
  static const Color limeMuted = Color(0xff252e12);
  static const Color amber = Color(0xffffb800);
  static const Color emerald = Color(0xff2ecc71);
  static const Color coral = Color(0xffff6e61);
  static const Color blue = Color(0xff5ea8ff);
  static const Color purple = Color(0xffa78bfa);
  static const Color textPrimary = Color(0xfff4f7f4);
  static const Color textMuted = Color(0xff9aa59e);
  static const Color textSubtle = Color(0xff6f7a73);
}

ThemeData buildFlashDropTheme() {
  const colorScheme = ColorScheme.dark(
    primary: AppColors.lime,
    onPrimary: AppColors.bg,
    primaryContainer: AppColors.limeMuted,
    onPrimaryContainer: AppColors.lime,
    secondary: AppColors.emerald,
    onSecondary: AppColors.bg,
    tertiary: AppColors.amber,
    onTertiary: AppColors.bg,
    error: AppColors.coral,
    onError: AppColors.bg,
    surface: AppColors.card,
    onSurface: AppColors.textPrimary,
    onSurfaceVariant: AppColors.textMuted,
    outline: AppColors.border,
    outlineVariant: AppColors.border,
  );

  final outlineBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: AppColors.border),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: AppColors.bg,
    canvasColor: AppColors.surface,
    dividerColor: AppColors.border,
    appBarTheme: const AppBarThemeData(
      backgroundColor: AppColors.bg,
      foregroundColor: AppColors.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: AppColors.textPrimary,
        fontSize: 19,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.2,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.cardElevated,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.border),
      ),
      titleTextStyle: const TextStyle(
        color: AppColors.textPrimary,
        fontSize: 19,
        fontWeight: FontWeight.w800,
      ),
      contentTextStyle: const TextStyle(
        color: AppColors.textMuted,
        fontSize: 14,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: AppColors.surface,
      hintStyle: const TextStyle(color: AppColors.textSubtle),
      labelStyle: const TextStyle(color: AppColors.textMuted),
      prefixIconColor: AppColors.textMuted,
      suffixIconColor: AppColors.textMuted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: outlineBorder,
      enabledBorder: outlineBorder,
      focusedBorder: outlineBorder.copyWith(
        borderSide: const BorderSide(color: AppColors.lime, width: 1.4),
      ),
      errorBorder: outlineBorder.copyWith(
        borderSide: const BorderSide(color: AppColors.coral),
      ),
      focusedErrorBorder: outlineBorder.copyWith(
        borderSide: const BorderSide(color: AppColors.coral, width: 1.4),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.card,
      selectedColor: AppColors.limeMuted,
      disabledColor: AppColors.surface,
      side: const BorderSide(color: AppColors.border),
      checkmarkColor: AppColors.lime,
      labelStyle: const TextStyle(
        color: AppColors.textPrimary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: const TextStyle(
        color: AppColors.lime,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.cardElevated,
      contentTextStyle: const TextStyle(
        color: AppColors.textPrimary,
        fontWeight: FontWeight.w600,
      ),
      actionTextColor: AppColors.lime,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.border),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.limeMuted,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const IconThemeData(color: AppColors.lime, size: 23);
        }
        return const IconThemeData(color: AppColors.textMuted, size: 22);
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const TextStyle(
            color: AppColors.lime,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          );
        }
        return const TextStyle(
          color: AppColors.textMuted,
          fontSize: 11,
          fontWeight: FontWeight.w500,
        );
      }),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.lime,
        foregroundColor: AppColors.bg,
        disabledBackgroundColor: AppColors.cardElevated,
        disabledForegroundColor: AppColors.textSubtle,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.textPrimary,
        side: const BorderSide(color: AppColors.border),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.lime,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.border,
      thickness: 1,
      space: 1,
    ),
  );
}

String readString(Object? value, [String fallback = '']) {
  if (value is String) return value;
  return fallback;
}

int readInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num && value.isFinite) return value.toInt();
  if (value is String) {
    final trimmed = value.trim();
    final parsedInt = int.tryParse(trimmed);
    if (parsedInt != null) return parsedInt;
    final parsedDouble = double.tryParse(trimmed);
    if (parsedDouble != null && parsedDouble.isFinite) {
      return parsedDouble.round();
    }
  }
  return fallback;
}

double readDouble(Object? value, [double fallback = 0]) {
  if (value is double) return value.isFinite ? value : fallback;
  if (value is num) {
    final d = value.toDouble();
    return d.isFinite ? d : fallback;
  }
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return fallback;
}

bool readBool(Object? value, [bool fallback = false]) {
  if (value is bool) return value;
  return fallback;
}

Map<String, dynamic> readMap(Object? value) {
  if (value is Map) {
    return value.map((key, entryValue) => MapEntry(key.toString(), entryValue));
  }
  return <String, dynamic>{};
}

List<dynamic> readList(Object? value) {
  if (value is List) return List<dynamic>.from(value);
  return <dynamic>[];
}

DateTime? readTimestamp(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  return null;
}

String formatPaise(int paise, {bool showDecimals = false}) {
  final isNegative = paise < 0;
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final remainder = abs % 100;
  final prefix = isNegative ? '-₹' : '₹';
  if (showDecimals || remainder != 0) {
    return '$prefix$rupees.${remainder.toString().padLeft(2, '0')}';
  }
  return '$prefix$rupees';
}

const List<String> _shortMonths = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String formatShortDateTime(DateTime? dt) {
  if (dt == null) return '';
  final local = dt.toLocal();
  final month = _shortMonths[local.month - 1];
  final hour24 = local.hour;
  final period = hour24 >= 12 ? 'PM' : 'AM';
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.day} $month, $hour12:$minute $period';
}

String formatDurationLeft(DateTime? deadline, DateTime now) {
  if (deadline == null) return '';
  final diff = deadline.difference(now);
  if (diff.isNegative || diff.inSeconds <= 0) return 'Ended';
  if (diff.inDays >= 1) {
    final hours = diff.inHours % 24;
    return '${diff.inDays}d ${hours}h';
  }
  if (diff.inHours >= 1) {
    final minutes = diff.inMinutes % 60;
    return '${diff.inHours}h ${minutes}m';
  }
  if (diff.inMinutes >= 1) {
    final seconds = diff.inSeconds % 60;
    return '${diff.inMinutes}m ${seconds}s';
  }
  return '${diff.inSeconds}s';
}

int discountPercent(int pricePaise, int mrpPaise) {
  if (mrpPaise <= 0 || pricePaise < 0 || pricePaise >= mrpPaise) return 0;
  final percent = (((mrpPaise - pricePaise) * 100) / mrpPaise).round();
  return percent.clamp(0, 99);
}

String orderStatusLabel(String status) {
  switch (status.trim().toLowerCase()) {
    case 'preview':
      return 'Preview';
    case 'pending_merchant':
      return 'Pending store';
    case 'accepted':
      return 'Accepted';
    case 'picking':
      return 'Packing';
    case 'ready_for_pickup':
      return 'Ready for pickup';
    case 'rider_assigned':
      return 'Rider assigned';
    case 'picked_up':
      return 'Picked up';
    case 'out_for_delivery':
      return 'Out for delivery';
    case 'delivered':
      return 'Delivered';
    case 'rejected':
      return 'Rejected';
    case 'cancelled':
      return 'Cancelled';
    case 'failed_delivery':
      return 'Delivery failed';
    case 'refund_pending':
      return 'Refund pending';
    default:
      final cleaned = status.trim().replaceAll('_', ' ');
      if (cleaned.isEmpty) return 'Unknown';
      return '${cleaned[0].toUpperCase()}${cleaned.substring(1)}';
  }
}

Color orderStatusColor(String status) {
  switch (status.trim().toLowerCase()) {
    case 'preview':
      return AppColors.textMuted;
    case 'pending_merchant':
      return AppColors.amber;
    case 'accepted':
    case 'picking':
      return AppColors.blue;
    case 'ready_for_pickup':
    case 'rider_assigned':
      return AppColors.purple;
    case 'picked_up':
    case 'out_for_delivery':
      return AppColors.lime;
    case 'delivered':
      return AppColors.emerald;
    case 'rejected':
    case 'cancelled':
    case 'failed_delivery':
      return AppColors.coral;
    case 'refund_pending':
      return AppColors.amber;
    default:
      return AppColors.textMuted;
  }
}

IconData categoryIcon(String category) {
  final normalized = category.trim().toLowerCase();
  if (normalized.isEmpty || normalized == 'all') return Icons.grid_view_rounded;
  if (normalized.contains('fruit') || normalized.contains('veg')) {
    return Icons.eco_outlined;
  }
  if (normalized.contains('dairy') || normalized.contains('breakfast')) {
    return Icons.egg_alt_outlined;
  }
  if (normalized.contains('pantry') || normalized.contains('staple')) {
    return Icons.kitchen_outlined;
  }
  if (normalized.contains('snack') || normalized.contains('drink')) {
    return Icons.local_cafe_outlined;
  }
  if (normalized.contains('home') || normalized.contains('clean')) {
    return Icons.cleaning_services_outlined;
  }
  if (normalized.contains('personal') || normalized.contains('beauty')) {
    return Icons.spa_outlined;
  }
  if (normalized.contains('frozen') || normalized.contains('ice')) {
    return Icons.ac_unit_rounded;
  }
  if (normalized.contains('bakery') || normalized.contains('bread')) {
    return Icons.bakery_dining_outlined;
  }
  if (normalized.contains('baby')) {
    return Icons.child_care_outlined;
  }
  if (normalized.contains('pet')) {
    return Icons.pets_outlined;
  }
  return Icons.shopping_bag_outlined;
}

String shortCategoryLabel(String category) {
  final trimmed = category.trim();
  final normalized = trimmed.toLowerCase();
  if (normalized.isEmpty || normalized == 'all') return 'All';
  if (normalized.contains('fruit') || normalized.contains('veg')) {
    return 'Produce';
  }
  if (normalized.contains('dairy') || normalized.contains('breakfast')) {
    return 'Dairy';
  }
  if (normalized.contains('pantry')) return 'Pantry';
  if (normalized.contains('snack') || normalized.contains('drink')) {
    return 'Snacks';
  }
  if (normalized.contains('home')) return 'Home';
  if (normalized.contains('personal')) return 'Care';
  if (normalized.contains('frozen')) return 'Frozen';
  if (normalized.contains('bakery')) return 'Bakery';
  if (normalized.contains('baby')) return 'Baby';
  if (normalized.contains('pet')) return 'Pets';
  final firstWord = trimmed.split(RegExp(r'\s+')).first;
  return firstWord.length > 10 ? '${firstWord.substring(0, 9)}…' : firstWord;
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
  }
}

class KpiTile extends StatelessWidget {
  const KpiTile({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.accent,
  });

  final String label;
  final String value;
  final IconData? icon;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final tint = accent ?? AppColors.lime;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 16, color: tint),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 22,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.4,
            ),
          ),
        ],
      ),
    );
  }
}

class EmptyStateCard extends StatelessWidget {
  const EmptyStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 12),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: AppColors.cardElevated,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              child: Icon(icon, color: AppColors.textMuted, size: 26),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 16),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class ErrorStateCard extends StatelessWidget {
  const ErrorStateCard({
    super.key,
    required this.message,
    this.onRetry,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.coral.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.coral.withValues(alpha: 0.35)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: AppColors.coral,
              size: 30,
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try again'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class EtaBadge extends StatelessWidget {
  const EtaBadge({
    super.key,
    required this.minutes,
    this.subtitle,
  });

  final int minutes;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final safeMinutes = minutes < 1 ? 1 : minutes;
    final fast = safeMinutes <= 15;
    final accent = fast ? AppColors.lime : AppColors.amber;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.bolt_rounded, size: 14, color: accent),
          const SizedBox(width: 3),
          Text(
            '$safeMinutes mins',
            style: TextStyle(
              color: accent,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.1,
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(width: 5),
            Text(
              '· $subtitle',
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.onTrailingTap,
  });

  final String title;
  final String? trailing;
  final VoidCallback? onTrailingTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
        ),
        if (trailing != null && trailing!.isNotEmpty)
          InkWell(
            onTap: onTrailingTap,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                trailing!,
                style: TextStyle(
                  color: onTrailingTap != null
                      ? AppColors.lime
                      : AppColors.textMuted,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class DialogFieldSpec {
  const DialogFieldSpec({
    required this.label,
    this.initialValue = '',
    this.hint,
    this.maxLines = 1,
    this.maxLength,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.obscureText = false,
    this.validator,
    this.presets = const <String>[],
  });

  final String label;
  final String initialValue;
  final String? hint;
  final int maxLines;
  final int? maxLength;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final bool obscureText;
  final String? Function(String?)? validator;
  final List<String> presets;
}

Future<List<String>?> showSafeFieldsDialog(
  BuildContext context, {
  required String title,
  String? subtitle,
  required List<DialogFieldSpec> fields,
  String confirmLabel = 'Save',
  String cancelLabel = 'Cancel',
}) {
  return showDialog<List<String>>(
    context: context,
    builder: (_) => _SafeFieldsDialog(
      title: title,
      subtitle: subtitle,
      fields: fields,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
    ),
  );
}

class _SafeFieldsDialog extends StatefulWidget {
  const _SafeFieldsDialog({
    required this.title,
    this.subtitle,
    required this.fields,
    required this.confirmLabel,
    required this.cancelLabel,
  });

  final String title;
  final String? subtitle;
  final List<DialogFieldSpec> fields;
  final String confirmLabel;
  final String cancelLabel;

  @override
  State<_SafeFieldsDialog> createState() => _SafeFieldsDialogState();
}

class _SafeFieldsDialogState extends State<_SafeFieldsDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final List<TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = widget.fields
        .map((spec) => TextEditingController(text: spec.initialValue))
        .toList(growable: false);
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final values = [
      for (var i = 0; i < _controllers.length; i++)
        widget.fields[i].obscureText
            ? _controllers[i].text
            : _controllers[i].text.trim(),
    ];
    Navigator.of(context).pop(values);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...[
                Text(
                  widget.subtitle!,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              for (var i = 0; i < widget.fields.length; i++) ...[
                if (widget.fields[i].presets.isNotEmpty) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: widget.fields[i].presets
                        .map(
                          (preset) => ActionChip(
                            label: Text(preset),
                            onPressed: () {
                              _controllers[i].text = preset;
                              _controllers[i].selection =
                                  TextSelection.collapsed(
                                    offset: preset.length,
                                  );
                            },
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 10),
                ],
                TextFormField(
                  controller: _controllers[i],
                  maxLines: widget.fields[i].obscureText
                      ? 1
                      : widget.fields[i].maxLines,
                  maxLength: widget.fields[i].maxLength,
                  keyboardType: widget.fields[i].keyboardType,
                  textCapitalization: widget.fields[i].textCapitalization,
                  obscureText: widget.fields[i].obscureText,
                  validator: widget.fields[i].validator,
                  decoration: InputDecoration(
                    labelText: widget.fields[i].label,
                    hintText: widget.fields[i].hint,
                  ),
                ),
                if (i < widget.fields.length - 1) const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
