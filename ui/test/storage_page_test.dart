// Storage left open under More: coming back to it shows what changed meanwhile.
import 'package:booktale/features/more/storage_page.dart';
import 'package:booktale/src/rust/api/downloads.dart';
import 'package:booktale/src/rust/frb_generated.dart';
import 'package:booktale/theme/paper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Rust implements RustLibApi {
  @override
  Future<List<DeviceBook>> crateApiDownloadsDeviceBooks() async => [];
  @override
  Future<BigInt> crateApiLibraryOwnBytes() async => BigInt.zero;
  @override
  Future<BigInt> crateApiLibraryCachedBytes() async => BigInt.zero;
  @override
  Future<String?> crateApiDownloadsContentDir() async => null;
  @override
  bool crateApiFoundFoundOn() => false;
  @override
  dynamic noSuchMethod(Invocation i) => i.memberName.toString().contains('LocalSize') ? BigInt.zero : super.noSuchMethod(i);
}

void main() {
  testWidgets('coming back to Storage shows the folder chosen meanwhile', (tester) async {
    RustLib.initMock(api: _Rust());
    String? where;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('booktale/folder'),
      (c) async => c.method == 'where' ? where : null,
    );
    Future<void> shown(bool on) async {
      await tester.pumpWidget(MaterialApp(theme: Paper.theme(), home: TickerMode(enabled: on, child: const StoragePage())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    await shown(true);
    expect(find.text('Inside the App'), findsOneWidget);
    await shown(false);
    where = 'Documents/Booktale';
    await shown(true);
    expect(find.text('Documents'), findsOneWidget);
  });
}
