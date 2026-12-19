// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

import 'package:flashdrop_ai/main.dart';
import 'package:flashdrop_ai/customer_shop.dart';

void main() {
  testWidgets('Offer carousel rotates and opens its category', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: CustomerShop())),
    );
    expect(find.text('Winter favourites'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Everyday essentials'), findsOneWidget);
    await tester.tap(find.text('Everyday essentials'));
    await tester.pumpAndSettle();
    expect(find.text('Basmati rice'), findsOneWidget);
  });
  testWidgets('FlashDrop signs in and renders marketplace home', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const FlashDrop());
    expect(find.text('FLASHDROP'), findsOneWidget);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1800));
    await tester.pumpAndSettle();
    expect(find.text('Drops move\nfaster together.'), findsOneWidget);
    await tester.ensureVisible(find.text('Explore demo'));
    await tester.tap(find.text('Explore demo'));
    await tester.pumpAndSettle();
    expect(
      find.text('Everything you need,\nall in one place.'),
      findsOneWidget,
    );
    expect(find.text('Popular essentials'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'banana');
    await tester.pump();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('Farm fresh bananas'), findsOneWidget);
    expect(find.text('Red delicious apples'), findsNothing);
    await tester.tap(find.text('Farm fresh bananas'));
    await tester.pumpAndSettle();
    expect(find.text('Product details'), findsOneWidget);
    await tester.tap(find.text('Add to basket'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View basket  →'));
    await tester.pumpAndSettle();
    expect(find.text('Your basket'), findsOneWidget);
    expect(find.text('₹49'), findsWidgets);
    await tester.tap(find.text('Review checkout'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Recipient name'),
      'Test Customer',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Phone number'),
      '9999999999',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Full delivery address'),
      '12 Example Street, Bengaluru 560001',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Continue to review'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Continue to review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue to review'));
    await tester.pumpAndSettle();
    expect(find.text('Review sample order'), findsOneWidget);
    await tester.tap(find.text('Confirm preview'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No payment or delivery was created'),
      findsOneWidget,
    );
    expect(find.text('Preview · ₹49'), findsOneWidget);
  });
}
