import 'dart:async';

import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'privacy_policy_sheet.dart';

class PrivacyPolicyGate extends StatefulWidget {
  const PrivacyPolicyGate({
    required this.navigatorKey,
    required this.child,
    super.key,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<PrivacyPolicyGate> createState() => _PrivacyPolicyGateState();
}

class _PrivacyPolicyGateState extends State<PrivacyPolicyGate> {
  PrivacyPolicyConsent get _consent => context.read<PrivacyPolicyConsent>();
  AppLifecycleListener? _lifecycle;
  ModalBottomSheetRoute<void>? _route;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycleChange);
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    _consent.setActive(
      lifecycleState == null || lifecycleState == AppLifecycleState.resumed,
    );
    unawaited(_consent.check());
    _scheduleRouteUpdate();
  }

  void _onLifecycleChange(AppLifecycleState state) {
    _consent.setActive(state == AppLifecycleState.resumed);
  }

  void _scheduleRouteUpdate() {
    if (!mounted) return;
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final navigator = widget.navigatorKey.currentState;
      if (navigator == null) return;

      final route = _route;
      switch (_consent.state.status) {
        case PrivacyPolicyStatus.ready:
          if (route != null && route.isActive) navigator.removeRoute(route);
          _route = null;
        case PrivacyPolicyStatus.checking:
          break;
        case PrivacyPolicyStatus.checkFailed:
        case PrivacyPolicyStatus.agreementRequired:
          if (route != null && route.isActive) return;
          final sheetRoute = ModalBottomSheetRoute<void>(
            builder: (_) => const PrivacyPolicySheet(),
            isScrollControlled: true,
            isDismissible: false,
            enableDrag: false,
            showDragHandle: false,
            useSafeArea: true,
            barrierLabel: MaterialLocalizations.of(
              context,
            ).modalBarrierDismissLabel,
          );
          _route = sheetRoute;
          unawaited(
            navigator.push(sheetRoute).then((_) {
              if (identical(_route, sheetRoute)) {
                _route = null;
                _scheduleRouteUpdate();
              }
            }),
          );
      }
    });
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<PrivacyPolicyConsent, PrivacyPolicyState>(
        listener: (_, _) => _scheduleRouteUpdate(),
        child: widget.child,
      );
}
