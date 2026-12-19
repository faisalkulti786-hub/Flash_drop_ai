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
import 'package:flashdrop_ai/app_state.dart';
import 'package:flashdrop_ai/app_theme.dart';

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

  group('app_theme helpers', () {
    test('formatPaise handles zero, whole, fractional, negative values', () {
      expect(formatPaise(0), '₹0');
      expect(formatPaise(4900), '₹49');
      expect(formatPaise(4950), '₹49.50');
      expect(formatPaise(4900, showDecimals: true), '₹49.00');
      expect(formatPaise(-1205), '-₹12.05');
      expect(formatPaise(5), '₹0.05');
    });

    test('discountPercent computes rounded clamp between 0 and 99', () {
      expect(discountPercent(8000, 10000), 20);
      expect(discountPercent(10000, 10000), 0);
      expect(discountPercent(12000, 10000), 0);
      expect(discountPercent(5000, 0), 0);
      expect(discountPercent(0, 10000), 99);
    });

    test('orderStatusLabel formats known and fallback statuses', () {
      expect(orderStatusLabel('pending_merchant'), 'Pending store');
      expect(orderStatusLabel('picking'), 'Packing');
      expect(orderStatusLabel('ready_for_pickup'), 'Ready for pickup');
      expect(orderStatusLabel('out_for_delivery'), 'Out for delivery');
      expect(orderStatusLabel('delivered'), 'Delivered');
      expect(orderStatusLabel('custom_state'), 'Custom state');
      expect(orderStatusLabel(''), 'Unknown');
    });

    test('readInt and readString parse defensively', () {
      expect(readInt(42), 42);
      expect(readInt(42.9), 42);
      expect(readInt('17'), 17);
      expect(readInt('17.6'), 18);
      expect(readInt(double.nan, 7), 7);
      expect(readInt(null, -1), -1);
      expect(readString('ok'), 'ok');
      expect(readString(123, 'fallback'), 'fallback');
      expect(readString(null), '');
    });

    test('shortCategoryLabel normalizes and truncates long labels', () {
      expect(shortCategoryLabel('All'), 'All');
      expect(shortCategoryLabel(''), 'All');
      expect(shortCategoryLabel('Fruits & vegetables'), 'Produce');
      expect(shortCategoryLabel('Dairy & breakfast'), 'Dairy');
      expect(shortCategoryLabel('Snacks & drinks'), 'Snacks');
      expect(shortCategoryLabel('Home care'), 'Home');
      expect(shortCategoryLabel('Personal care'), 'Care');
      expect(shortCategoryLabel('Superlongcategoryname'), 'Superlong…');
    });
  });

  group('app_state controllers and models', () {
    test(
      'CartController enforces merchant guard, stock caps, savings, and clear',
      () {
        final cart = CartController();
        addTearDown(cart.dispose);

        final firstError = cart.addItem(
          const CartItem(
            productId: 'p1',
            merchantId: 'm1',
            name: 'Milk',
            unit: '1 L',
            pricePaise: 10000,
            mrpPaise: 12000,
            availableStock: 3,
          ),
        );
        expect(firstError, isNull);
        expect(cart.count, 1);
        expect(cart.subtotalPaise, 10000);
        expect(cart.mrpSavingsPaise, 2000);
        expect(cart.freeDeliveryGapPaise, 39900);

        // Single-merchant guard.
        final otherStoreError = cart.addItem(
          const CartItem(
            productId: 'p2',
            merchantId: 'm2',
            name: 'Rice',
            pricePaise: 15000,
          ),
        );
        expect(otherStoreError, isNotNull);
        expect(otherStoreError, contains('another store'));
        expect(cart.count, 1);

        // Increment capped at availableStock (3).
        cart.increment('p1');
        cart.increment('p1');
        cart.increment('p1');
        expect(cart.quantityOf('p1'), 3);
        expect(cart.subtotalPaise, 30000);
        expect(cart.mrpSavingsPaise, 6000);
        expect(cart.freeDeliveryGapPaise, 19900);

        // Max-quantity guard when adding directly.
        final maxError = cart.addItem(
          const CartItem(
            productId: 'p3',
            merchantId: 'm1',
            name: 'Sugar',
            pricePaise: 5000,
            availableStock: 20,
            quantity: 11,
          ),
        );
        expect(maxError, isNotNull);

        cart.setCouponCode(' flash10 ');
        expect(cart.couponCode, 'FLASH10');
        cart.setTipPaise(-100);
        expect(cart.tipPaise, 0);
        cart.setTipPaise(2000);
        expect(cart.tipPaise, 2000);
        cart.setSubstitutionPref('invalid');
        expect(cart.substitutionPref, 'replace_similar');
        cart.setSubstitutionPref('refund');
        expect(cart.substitutionPref, 'refund');

        expect(cart.toQuoteItems(), [
          <String, dynamic>{'productId': 'p1', 'quantity': 3},
        ]);

        // Decrement down to empty resets couponCode.
        cart.decrement('p1');
        cart.decrement('p1');
        expect(cart.quantityOf('p1'), 1);
        cart.decrement('p1');
        expect(cart.count, 0);
        expect(cart.couponCode, isNull);

        cart.addItem(
          const CartItem(
            productId: 'p4',
            merchantId: 'm1',
            name: 'Bread',
            pricePaise: 50000,
            mrpPaise: 50000,
          ),
        );
        cart.setCouponCode('FREESHIP');
        cart.setTipPaise(1500);
        expect(cart.freeDeliveryGapPaise, 0);

        cart.clear();
        expect(cart.count, 0);
        expect(cart.subtotalPaise, 0);
        expect(cart.couponCode, isNull);
        expect(cart.tipPaise, 0);
      },
    );

    test('RoleSession computes availableRoles and hasRole accurately', () {
      const base = RoleSession(uid: 'u1');
      expect(base.availableRoles, [AppRole.customer]);
      expect(base.hasRole(AppRole.customer), isTrue);
      expect(base.hasRole(AppRole.merchant), isFalse);
      expect(base.hasRole(AppRole.picker), isFalse);
      expect(base.hasRole(AppRole.rider), isFalse);
      expect(base.hasRole(AppRole.support), isFalse);
      expect(base.hasRole(AppRole.admin), isFalse);

      // Pending accounts or active picker without merchantId grant no role.
      const pending = RoleSession(
        uid: 'u2',
        merchantStatus: 'pending',
        pickerStatus: 'active',
        pickerMerchantId: '',
        riderStatus: 'pending',
      );
      expect(pending.availableRoles, [AppRole.customer]);
      expect(pending.hasRole(AppRole.merchant), isFalse);
      expect(pending.hasRole(AppRole.picker), isFalse);
      expect(pending.hasRole(AppRole.rider), isFalse);

      const allRoles = RoleSession(
        uid: 'u3',
        merchantStatus: 'approved',
        pickerStatus: 'active',
        pickerMerchantId: 'm1',
        riderStatus: 'approved',
        isSupport: true,
        isAdmin: true,
      );
      expect(allRoles.availableRoles, [
        AppRole.customer,
        AppRole.merchant,
        AppRole.picker,
        AppRole.rider,
        AppRole.support,
        AppRole.admin,
      ]);
      for (final role in AppRole.values) {
        expect(allRoles.hasRole(role), isTrue);
      }
    });
  });
}
