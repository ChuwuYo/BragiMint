import 'package:flutter/material.dart';

import '../../constants.dart';

class StatusCallout extends StatelessWidget {
  const StatusCallout({
    super.key,
    required this.icon,
    required this.color,
    required this.text,
    this.showSpinner = false,
    this.onDismiss,
    this.dismissTooltip,
  });

  final IconData icon;
  final Color color;
  final String text;
  final bool showSpinner;
  final VoidCallback? onDismiss;
  final String? dismissTooltip;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppConstants.spacingMediumSmall),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusMedium),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          if (showSpinner)
            SizedBox(
              width: AppConstants.iconSizeSmall,
              height: AppConstants.iconSizeSmall,
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            )
          else
            Icon(icon, size: AppConstants.iconSizeNotice, color: color),
          const SizedBox(width: AppConstants.spacingSmall),
          Expanded(
            child: Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
          if (onDismiss != null) ...[
            const SizedBox(width: AppConstants.spacingExtraSmall),
            IconButton(
              onPressed: onDismiss,
              tooltip: dismissTooltip,
              icon: Icon(
                Icons.close,
                size: AppConstants.iconSizeSmall,
                color: color,
              ),
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
