import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import '../../../../Global/widgets/file_viewer.dart' show storageImageProvider;

enum LeaveStatus { notApplied, pending, approved, rejected }

class EmployeeListTile extends StatelessWidget {
  final String name;
  final String role;
  final String initials;
  final VoidCallback? onPresent;
  final VoidCallback? onAbsent;
  final VoidCallback? onViewLocation;
  final VoidCallback? onViewCheckInLocation;
  final VoidCallback? onViewCheckOutLocation;
  final String? reportLocation;
  final String? markedByName;
  final String? markedByDesignation;
  final bool isLocationMismatch;
  final String? distance;
  final String? submissionTime;
  final LeaveStatus? leaveStatus;
  final String? leaveTypeName;
  final String? leaveDetails;
  final DateTime? leaveFromDate;
  final DateTime? leaveUptoDate;
  final String? designation;
  final String? userTag;
  final String? imageUrl;
  final String? checkInTime;
  final String? checkInStatus;
  final String? checkInStatusLabel;
  final String? checkInLocation;
  final String? checkInDistance;
  final String? checkInQrOrCode;
  final String? checkOutTime;
  final String? checkOutStatus;
  final String? checkOutStatusLabel;
  final String? checkOutLocation;
  final String? checkOutDistance;
  final String? checkOutQrOrCode;
  final String? officeOrField;

  const EmployeeListTile({
    super.key,
    required this.name,
    required this.role,
    required this.initials,
    this.onPresent,
    this.onAbsent,
    this.onViewLocation,
    this.onViewCheckInLocation,
    this.onViewCheckOutLocation,
    this.reportLocation,
    this.markedByName,
    this.markedByDesignation,
    this.isLocationMismatch = false,
    this.distance,
    this.submissionTime,
    this.leaveStatus,
    this.leaveTypeName,
    this.leaveDetails,
    this.leaveFromDate,
    this.leaveUptoDate,
    this.designation,
    this.userTag,
    this.imageUrl,
    this.checkInTime,
    this.checkInStatus,
    this.checkInStatusLabel,
    this.checkInLocation,
    this.checkInDistance,
    this.checkInQrOrCode,
    this.checkOutTime,
    this.checkOutStatus,
    this.checkOutStatusLabel,
    this.checkOutLocation,
    this.checkOutDistance,
    this.checkOutQrOrCode,
    this.officeOrField,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: colorScheme.outline.withValues(alpha: 0.4),
          border: Border.all(
            color: colorScheme.outline.withValues(alpha: 0.6),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              spacing: 12,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: colorScheme.primary.withValues(alpha: 0.15),
                  backgroundImage: imageUrl != null && imageUrl!.isNotEmpty
                      ? storageImageProvider(imageUrl!)
                      : null,
                  child: imageUrl == null || imageUrl!.isEmpty
                      ? Text(
                          initials,
                          style: textTheme.labelMedium?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        )
                      : null,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: textTheme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (role.isNotEmpty)
                        Text(
                          role,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      if (designation != null && designation!.isNotEmpty || userTag != null && userTag!.isNotEmpty || officeOrField != null && officeOrField!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (designation != null && designation!.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.purple.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.purple.withValues(alpha: 0.3)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.work_outline, size: 14, color: Colors.purple),
                                    const SizedBox(width: 4),
                                    Text(
                                      designation!,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: Colors.purple,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (userTag != null && userTag!.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.teal.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.teal.withValues(alpha: 0.3)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.person_outline_rounded, size: 14, color: Colors.teal),
                                    const SizedBox(width: 4),
                                    Text(
                                      userTag!,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: Colors.teal,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (officeOrField != null && officeOrField!.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: officeOrField == 'office'
                                      ? Colors.blue.withValues(alpha: 0.1)
                                      : Colors.amber.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: officeOrField == 'office'
                                        ? Colors.blue.withValues(alpha: 0.3)
                                        : Colors.amber.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      officeOrField == 'office'
                                          ? Icons.business_rounded
                                          : Icons.explore_outlined,
                                      size: 14,
                                      color: officeOrField == 'office'
                                          ? Colors.blue
                                          : Colors.amber.shade700,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      officeOrField == 'office' ? 'Office' : 'Field',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: officeOrField == 'office'
                                            ? Colors.blue
                                            : Colors.amber.shade700,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                      if (checkInTime != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.green.withValues(alpha: 0.2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    'Check-in',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: Colors.green,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if (checkInQrOrCode != null && (checkInQrOrCode == 'qr' || checkInQrOrCode == 'code'))
                                    Padding(
                                      padding: const EdgeInsets.only(left: 6),
                                      child: _QrCodeBadge(type: checkInQrOrCode!),
                                    ),
                                  const Spacer(),
                                  if (onViewCheckInLocation != null)
                                    SizedBox(
                                      height: 24,
                                      child: ElevatedButton.icon(
                                        onPressed: onViewCheckInLocation,
                                        icon: const Icon(Icons.map_outlined, size: 12),
                                        label: const Text('View Location', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Theme.of(context).colorScheme.primary,
                                          foregroundColor: Theme.of(context).colorScheme.onPrimary,
                                          padding: const EdgeInsets.symmetric(horizontal: 8),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              _DetailRow(
                                icon: Icons.access_time_rounded,
                                text: checkInTime!,
                                suffix: checkInStatus != null && checkInStatusLabel != null
                                    ? _StatusBadge(
                                        label: checkInStatusLabel!,
                                        color: checkInStatus == 'late' ? Colors.red : Colors.green,
                                      )
                                    : null,
                              ),
                              if (checkInLocation != null && checkInLocation!.isNotEmpty)
                                _DetailRow(icon: Icons.location_on_outlined, text: checkInLocation!),
                              if (checkInDistance != null && checkInDistance!.isNotEmpty)
                                _DetailRow(icon: Icons.straighten_rounded, text: checkInDistance!),
                            ],
                          ),
                        ),
                      ],
                      if (checkOutTime != null) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.orange.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.orange.withValues(alpha: 0.2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    'Check-out',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: Colors.orange,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if (checkOutQrOrCode != null && (checkOutQrOrCode == 'qr' || checkOutQrOrCode == 'code'))
                                    Padding(
                                      padding: const EdgeInsets.only(left: 6),
                                      child: _QrCodeBadge(type: checkOutQrOrCode!),
                                    ),
                                  const Spacer(),
                                  if (onViewCheckOutLocation != null)
                                    SizedBox(
                                      height: 24,
                                      child: ElevatedButton.icon(
                                        onPressed: onViewCheckOutLocation,
                                        icon: const Icon(Icons.map_outlined, size: 12),
                                        label: const Text('View Location', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Theme.of(context).colorScheme.primary,
                                          foregroundColor: Theme.of(context).colorScheme.onPrimary,
                                          padding: const EdgeInsets.symmetric(horizontal: 8),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              _DetailRow(
                                icon: Icons.access_time_rounded,
                                text: checkOutTime!,
                                suffix: checkOutStatus != null && checkOutStatusLabel != null
                                    ? _StatusBadge(
                                        label: checkOutStatusLabel!,
                                        color: checkOutStatus == 'early' ? Colors.red : Colors.green,
                                      )
                                    : null,
                              ),
                              if (checkOutLocation != null && checkOutLocation!.isNotEmpty)
                                _DetailRow(icon: Icons.location_on_outlined, text: checkOutLocation!),
                              if (checkOutDistance != null && checkOutDistance!.isNotEmpty)
                                _DetailRow(icon: Icons.straighten_rounded, text: checkOutDistance!),
                            ],
                          ),
                        ),
                      ],
                      if (checkInTime == null) ...[
                        if (reportLocation != null) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Icon(
                                Icons.location_on_outlined,
                                size: 14,
                                color: isLocationMismatch
                                    ? Colors.red
                                    : colorScheme.onSurface.withValues(alpha: 0.5),
                              ),
                              const SizedBox(width: 2),
                              Text(
                                reportLocation!,
                                style: textTheme.bodySmall?.copyWith(
                                  color: isLocationMismatch
                                      ? Colors.red
                                      : colorScheme.onSurface.withValues(alpha: 0.5),
                                  fontWeight: isLocationMismatch
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                ),
                              ),
                            ],
                          ),
                          if (isLocationMismatch && distance != null && distance!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(left: 16, top: 2),
                              child: Text(
                                distance!,
                                style: textTheme.bodySmall?.copyWith(
                                  color: Colors.red.withValues(alpha: 0.7),
                                  fontSize: 11,
                                ),
                              ),
                            ),
                        ],
                        if (submissionTime != null) ...[
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Icon(
                                Icons.access_time_rounded,
                                size: 14,
                                color: colorScheme.onSurface.withValues(alpha: 0.5),
                              ),
                              const SizedBox(width: 2),
                              Text(
                                submissionTime!,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurface.withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                      if (markedByName != null) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Icon(
                              Icons.admin_panel_settings_outlined,
                              size: 12,
                              color: colorScheme.onSurface.withValues(alpha: 0.5),
                            ),
                            const SizedBox(width: 2),
                            Flexible(
                              child: Text(
                                'Marked by $markedByName',
                                style: textTheme.labelSmall?.copyWith(
                                  color: colorScheme.onSurface.withValues(alpha: 0.5),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (markedByDesignation != null) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                decoration: BoxDecoration(
                                  color: Colors.purple.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: Colors.purple.withValues(alpha: 0.3)),
                                ),
                                child: Text(
                                  markedByDesignation!,
                                  style: textTheme.labelSmall?.copyWith(
                                    fontSize: 9,
                                    color: Colors.purple,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                      if (leaveStatus != null) ...[
                        const SizedBox(height: 6),
                        _LeaveStatusBadge(
                          status: leaveStatus!,
                          name: leaveTypeName,
                          details: leaveDetails,
                          fromDate: leaveFromDate,
                          uptoDate: leaveUptoDate,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (onPresent != null || onAbsent != null || (onViewLocation != null && reportLocation != null)) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  if (onViewLocation != null && reportLocation != null) ...[
                    Expanded(
                      child: SizedBox(
                        height: 32,
                        child: ElevatedButton.icon(
                          onPressed: onViewLocation,
                          icon: const Icon(Icons.location_on_outlined, size: 16),
                          label: const Text('View Location', style: TextStyle(fontSize: 12)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blue.withValues(alpha: 0.1),
                            foregroundColor: Colors.blue,
                            elevation: 0,
                            shadowColor: Colors.transparent,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ),
                    ),
                    if (onPresent != null || onAbsent != null) const SizedBox(width: 8),
                  ],
                  if (onPresent != null)
                    Expanded(
                      child: SizedBox(
                        height: 32,
                        child: ElevatedButton.icon(
                          onPressed: onPresent,
                          icon: const Icon(Icons.check_circle_outline, size: 16),
                          label: const Text('Mark as Present', style: TextStyle(fontSize: 12)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green.withValues(alpha: 0.1),
                            foregroundColor: Colors.green,
                            elevation: 0,
                            shadowColor: Colors.transparent,
                            side: const BorderSide(color: Colors.green),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (onPresent != null && onAbsent != null)
                    const SizedBox(width: 8),
                  if (onAbsent != null)
                    Expanded(
                      child: SizedBox(
                        height: 32,
                        child: ElevatedButton.icon(
                          onPressed: onAbsent,
                          icon: const Icon(Icons.cancel_outlined, size: 16),
                          label: const Text('Mark as Absent', style: TextStyle(fontSize: 12)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red.withValues(alpha: 0.1),
                            foregroundColor: Colors.red,
                            elevation: 0,
                            shadowColor: Colors.transparent,
                            side: const BorderSide(color: Colors.red),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? suffix;
  const _DetailRow({required this.icon, required this.text, this.suffix});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(icon, size: 13, color: colorScheme.onSurface.withValues(alpha: 0.5)),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.5),
                fontSize: 11,
              ),
              overflow: TextOverflow.visible,
              softWrap: true,
            ),
          ),
          if (suffix != null) ...[
            const SizedBox(width: 6),
            suffix!,
          ],
        ],
      ),
    );
  }
}

class _QrCodeBadge extends StatelessWidget {
  final String type;
  const _QrCodeBadge({required this.type});

  @override
  Widget build(BuildContext context) {
    final (icon, label, color) = type == 'qr'
        ? (Icons.qr_code_rounded, 'QR', Colors.indigo)
        : (Icons.security_rounded, 'OTP', Colors.teal);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontSize: 10,
              color: color,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _StatusBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }
}

class _LeaveStatusBadge extends StatelessWidget {
  final LeaveStatus status;
  final String? name;
  final String? details;
  final DateTime? fromDate;
  final DateTime? uptoDate;
  const _LeaveStatusBadge({
    required this.status,
    this.name,
    this.details,
    this.fromDate,
    this.uptoDate,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final leaveColor = switch (status) {
      LeaveStatus.pending  => Colors.orange,
      LeaveStatus.rejected => Colors.red,
      _                    => const Color(0xFF3B82F6),
    };

    final label = name ?? switch (status) {
      LeaveStatus.notApplied => 'No Leave Applied',
      LeaveStatus.pending    => 'Leave Pending',
      LeaveStatus.approved   => 'Leave Approved',
      LeaveStatus.rejected   => 'Leave Rejected',
    };

    final statusText = switch (status) {
      LeaveStatus.notApplied => 'Not Applied',
      LeaveStatus.pending    => 'Pending',
      LeaveStatus.approved   => 'Approved',
      LeaveStatus.rejected   => 'Rejected',
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: leaveColor.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: leaveColor.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.event_available_outlined, size: 14, color: leaveColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: textTheme.labelSmall?.copyWith(
                    color: leaveColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: leaveColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  statusText,
                  style: textTheme.labelSmall?.copyWith(
                    color: leaveColor,
                    fontWeight: FontWeight.w600,
                    fontSize: 10,
                  ),
                ),
              ),
            ],
          ),
          if (fromDate != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.calendar_today_rounded, size: 12, color: leaveColor),
                const SizedBox(width: 4),
                Text(
                  () {
                    final fmt = DateFormat('dd MMM yyyy');
                    final f = fmt.format(fromDate!);
                    final u = uptoDate != null ? fmt.format(uptoDate!) : null;
                    return u != null && u != f ? '$f – $u' : f;
                  }(),
                  style: textTheme.labelSmall?.copyWith(
                    color: leaveColor.withValues(alpha: 0.75),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ],
          if (details != null && details!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              details!,
              style: textTheme.bodySmall?.copyWith(
                color: leaveColor.withValues(alpha: 0.7),
                fontSize: 11,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}
