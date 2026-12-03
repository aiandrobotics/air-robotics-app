import 'package:air_robotics_app/core/ble/ble_providers.dart';
import 'package:air_robotics_app/core/fleet/fleet_providers.dart';
import 'package:air_robotics_app/core/fleet/fleet_storage_service.dart';
import 'package:air_robotics_app/core/fleet/registered_robot.dart';
import 'package:air_robotics_app/core/utils/external_links.dart';
import 'package:air_robotics_app/screens/add_device_catalog_screen.dart';
import 'package:air_robotics_app/screens/landing_dashboard_screen.dart';
import 'package:air_robotics_app/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../mocks/mock_ble_transport.dart';

void main() {
  tearDown(() {
    ExternalLinks.debugLaunchOverride = null;
  });

  group('ExternalLinks URL resolution', () {
    test('returns Fabrica docs URL for Fabrica model or name', () {
      expect(
        ExternalLinks.docsUrlForRobot(modelNumber: 'Fabrica-DevKit-v1'),
        ExternalLinks.fabricaDocsUrl,
      );
      expect(
        ExternalLinks.docsUrlForRobot(name: 'Fabrica-01'),
        ExternalLinks.fabricaDocsUrl,
      );
    });

    test('prefers explicit profileDocsUrl when provided', () {
      expect(
        ExternalLinks.docsUrlForRobot(
          modelNumber: 'Custom-v2',
          profileDocsUrl: 'https://air-robotics.ai/docs/custom/',
        ),
        'https://air-robotics.ai/docs/custom/',
      );
    });

    test('falls back to homeUrl for unknown robot', () {
      expect(
        ExternalLinks.docsUrlForRobot(modelNumber: 'AIR-Generic'),
        ExternalLinks.homeUrl,
      );
    });
  });

  group('External links UI integration', () {
    testWidgets('SettingsScreen exposes Home and Fabrica docs links', (
      tester,
    ) async {
      final launched = <Uri>[];
      ExternalLinks.debugLaunchOverride = (uri) async {
        launched.add(uri);
        return true;
      };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings_home_link_tile')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('settings_fabrica_docs_tile')));
      await tester.pump();

      expect(launched, [
        Uri.parse(ExternalLinks.homeUrl),
        Uri.parse(ExternalLinks.fabricaDocsUrl),
      ]);
    });

    testWidgets('AddDeviceCatalogScreen exposes Fabrica documentation button', (
      tester,
    ) async {
      final launched = <Uri>[];
      ExternalLinks.debugLaunchOverride = (uri) async {
        launched.add(uri);
        return true;
      };

      final transport = MockBleTransport();
      final fleetStorage = InMemoryFleetStorageService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bleTransportProvider.overrideWithValue(transport),
            fleetStorageProvider.overrideWithValue(fleetStorage),
          ],
          child: const MaterialApp(home: AddDeviceCatalogScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final docsButton = find.byKey(const Key('fabrica_catalog_docs_button'));
      await tester.ensureVisible(docsButton);
      await tester.tap(docsButton);
      await tester.pump();

      expect(launched, [Uri.parse(ExternalLinks.fabricaDocsUrl)]);
    });

    testWidgets(
      'LandingDashboardScreen exposes Home link and per-robot docs link',
      (tester) async {
        final launched = <Uri>[];
        ExternalLinks.debugLaunchOverride = (uri) async {
          launched.add(uri);
          return true;
        };

        final transport = MockBleTransport();
        final fleetStorage = InMemoryFleetStorageService();
        final robot = RegisteredRobot(
          id: 'fabrica-1',
          name: 'Fabrica-01',
          modelNumber: 'Fabrica',
          pairedAt: DateTime(2026, 1, 1),
        );
        await fleetStorage.saveRobot(robot);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              bleTransportProvider.overrideWithValue(transport),
              fleetStorageProvider.overrideWithValue(fleetStorage),
            ],
            child: const MaterialApp(home: LandingDashboardScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.byKey(const Key('robot_docs_fabrica-1')));
        await tester.pump();

        final homeCard = find.byKey(const Key('home_website_card'));
        await tester.ensureVisible(homeCard);
        await tester.tap(homeCard);
        await tester.pump();

        expect(launched, [
          Uri.parse(ExternalLinks.fabricaDocsUrl),
          Uri.parse(ExternalLinks.homeUrl),
        ]);
      },
    );
  });
}
