import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';
import 'package:navin_journal_consumer/design/living_book_launch.dart';

Widget host({bool ready=true,bool reduced=false,bool dark=false,
  required WidgetBuilder destination}) => MaterialApp(
    theme:dark?JournalTheme.dark():JournalTheme.light(),
    builder:(context,child)=>MediaQuery(data:MediaQuery.of(context)
      .copyWith(disableAnimations:reduced),child:child!),
    home:LivingBookLaunchGate(preferencesReady:ready,destination:destination));

void main(){
  testWidgets('normal cold launch lasts 3400ms before mounting destination',(tester) async{
    var builds=0;
    Widget destination(BuildContext _){builds++;return const Text('private gate');}
    await tester.pumpWidget(host(destination:destination));
    await tester.pump();
    expect(find.byKey(const ValueKey('living-book-launch')),findsOneWidget);
    expect(builds,0);
    await tester.pump(const Duration(milliseconds:3000));
    expect(builds,0);
    await tester.pump(const Duration(milliseconds:399));
    expect(builds,0);
    await tester.pump(const Duration(milliseconds:1));
    // Allow a display frame for ticker completion and destination rebuild.
    // The strict 3399 ms no-destination assertion above remains unchanged.
    await tester.pump(const Duration(milliseconds:16));
    expect(find.text('private gate'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('preference read holds launch; reduced motion skips delay',(tester) async{
    Widget destination(BuildContext _)=>const Text('privacy gate');
    await tester.pumpWidget(host(ready:false,destination:destination));
    await tester.pump(const Duration(seconds:5));
    expect(find.text('privacy gate'),findsNothing);
    await tester.pumpWidget(host(reduced:true,destination:destination));
    await tester.pump();
    expect(find.text('privacy gate'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('ordinary parent rebuild and theme change do not replay',(tester) async{
    Widget destination(BuildContext _)=>const Text('home');
    await tester.pumpWidget(host(destination:destination));
    await tester.pump();
    await tester.pump(LivingBookLaunchGate.duration);
    await tester.pump(const Duration(milliseconds:16));
    expect(find.text('home'),findsOneWidget);
    await tester.pumpWidget(host(dark:true,destination:destination));
    await tester.pump();
    expect(find.byKey(const ValueKey('living-book-launch')),findsNothing);
    expect(find.text('home'),findsOneWidget);
  });

  testWidgets('small landscape and large text do not overflow launch',(tester) async{
    await tester.binding.setSurfaceSize(const Size(320,200));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.dark(),
      builder:(context,child)=>MediaQuery(data:MediaQuery.of(context)
        .copyWith(textScaler:TextScaler.linear(2)),child:child!),
      home:LivingBookLaunchGate(preferencesReady:true,
        destination:(_)=>const Text('ready'))));
    await tester.pump(const Duration(milliseconds:2700));
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });
}
