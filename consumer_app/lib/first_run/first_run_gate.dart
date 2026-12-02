import 'dart:async';
import 'package:flutter/material.dart';
import '../design/journal_components.dart';
import 'first_run_controller.dart';
import 'welcome_screen.dart';
import 'onboarding_screen.dart';
import 'setup_screen.dart';

/// Parent owns the controller and supplies real home/unlock/recovery widgets.
/// Never mount this with an in-memory adapter in a consumer build.
class FirstRunGate extends StatefulWidget {
  const FirstRunGate({super.key, required this.controller, required this.home,
    this.locked, this.recovery, this.onRestore, this.restorePage, this.accountPage, this.onSignUp, this.onSignIn, this.allowPersonalization = true, this.allowAppearance = true, this.animateWelcomeMark = true});
  final FirstRunController controller;
  final bool allowPersonalization, allowAppearance, animateWelcomeMark;
  final WidgetBuilder home;
  final WidgetBuilder? locked, recovery, restorePage, accountPage;
  final VoidCallback? onRestore, onSignUp, onSignIn;
  @override
  State<FirstRunGate> createState() => _FirstRunGateState();
}
class _FirstRunGateState extends State<FirstRunGate> {
  bool _animated = false;
  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.inspect());
  }
  @override
  void didUpdateWidget(covariant FirstRunGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _animated = false;
      unawaited(widget.controller.inspect());
    }
  }
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller, builder: (context, _) {
      final c = widget.controller;
      switch (c.stage) {
        case FirstRunStage.inspecting:
        case FirstRunStage.creating:
          return PopScope(canPop: false, child: Scaffold(body: Center(
            child: Semantics(label: c.stage == FirstRunStage.creating
              ? 'Creating your journal' : 'Opening your journal',
              child: const CircularProgressIndicator()))));
        case FirstRunStage.welcome:
          final animate = widget.animateWelcomeMark && !_animated;
          _animated = true;
          return WelcomeScreen(onStartLocally: c.startTour,
            onRestore: widget.restorePage == null ? widget.onRestore : () async {
              await Navigator.of(context).push<bool>(MaterialPageRoute(builder: widget.restorePage!));
              if (mounted) unawaited(c.inspect());
            }, onSignUp: widget.accountPage==null?widget.onSignUp:()async{
              final proceed=await Navigator.of(context).push<bool>(MaterialPageRoute(builder:widget.accountPage!));
              if(mounted&&proceed==true&&c.stage==FirstRunStage.welcome)c.startTour();
            }, onSignIn: widget.accountPage==null?widget.onSignIn:()async{
              final proceed=await Navigator.of(context).push<bool>(MaterialPageRoute(builder:widget.accountPage!));
              if(mounted&&proceed==true&&c.stage==FirstRunStage.welcome)c.startTour();
            }, animateMark: animate);
        case FirstRunStage.tour:
          return PopScope(canPop: false, onPopInvokedWithResult: (didPop, _) {
            if (!didPop) c.backToWelcome();
          }, child: OnboardingScreen(onFinish: c.finishTour));
        case FirstRunStage.setup:
          return PopScope(canPop: false, onPopInvokedWithResult: (didPop, _) {
            if (!didPop) c.backToWelcome();
          }, child: FirstJournalSetup(onCreate: (r) => unawaited(c.create(r)),
            onBack: c.backToWelcome, allowPersonalization: widget.allowPersonalization,
            allowAppearance: widget.allowAppearance));
        case FirstRunStage.home:
          return widget.home(context);
        case FirstRunStage.locked:
          return widget.locked?.call(context) ?? _blocked(c, 'Your journal is locked',
            'Unlock is not available here. Your existing journal has not been replaced.');
        case FirstRunStage.recovery:
          return widget.recovery?.call(context) ?? _blocked(c, 'Recovery needs attention',
            'An existing recovery operation needs to be resolved before creating a journal.');
        case FirstRunStage.blocked:
          return _blocked(c, 'We could not open your journal',
            c.creationUncertain
              ? 'Creation could not be confirmed. Check the existing state before trying again.'
              : 'The journal state could not be verified. No reset will be attempted.');
      }
    });

  Widget _blocked(FirstRunController c, String title, String description) =>
    Scaffold(body: JournalPage(child: JournalMessage(icon: Icons.lock_outline,
      title: title, description: description, isError: true,
      actionLabel: 'Check again', onAction: () => unawaited(c.inspect()))));
}
