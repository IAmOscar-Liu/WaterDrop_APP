import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_ad_ecommerce/provider/user_consent_provider.dart';

/// Registered outside sync hosts so a foreground consent check pauses transports
/// before they can resume using a policy cached before the App went inactive.
class ConsentSessionHost extends ConsumerStatefulWidget {
  const ConsentSessionHost({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<ConsentSessionHost> createState() => _ConsentSessionHostState();
}

class _ConsentSessionHostState extends ConsumerState<ConsentSessionHost>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(
        ref.read(userConsentProvider).refresh(blockWhileChecking: true),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
