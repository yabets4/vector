// Renders the Company page offscreen with real Windows fonts and saves a PNG.
// Run: flutter test test/render_company_test.dart --dart-define=OUT=<png path>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:esx_desktop/screens/company.dart';
import 'package:esx_desktop/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    if (File(f).existsSync()) l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await l.load();
}

void main() {
  for (final width in [1160.0, 760.0]) {
  testWidgets('render company page $width', (t) async {
    const out = String.fromEnvironment('OUT');
    if (out.isEmpty) return;
    final pub = '${Platform.environment['LOCALAPPDATA']}/Pub/Cache/hosted/pub.dev/fluentui_system_icons-1.1.273/lib/fonts';
    await t.runAsync(() async {
      await _font('Segoe UI', [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\seguisb.ttf', r'C:\Windows\Fonts\segoeuib.ttf']);
      await _font('Bahnschrift', [r'C:\Windows\Fonts\bahnschrift.ttf']);
      await _font('Cascadia Mono', [r'C:\Windows\Fonts\CascadiaMono.ttf']);
      await _font('MaterialIcons', [r'D:\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf']);
      await _font('packages/fluentui_system_icons/FluentSystemIcons-Regular', ['$pub/FluentSystemIcons-Regular.ttf']);
      await _font('packages/fluentui_system_icons/FluentSystemIcons-Filled', ['$pub/FluentSystemIcons-Filled.ttf']);
    });

    final prices = <Map<String, dynamic>>[];
    for (final l in File(r'D:\ESX\data\prices_daily.csv').readAsLinesSync().skip(1)) {
      final c = l.split(',');
      if (c[0] == 'GDAB' && double.tryParse(c[2]) != null) prices.add({'date': c[1], 'close': double.parse(c[2])});
    }
    final row = {
      'symbol': 'GDAB', 'company': 'Gadaa Bank Share Company', 'type': 'bank', 'price': 1055.0, 'chg_1d_pct': 0.48, 'chg_1m_pct': -6.2,
      'price_date': '2026-12-02T13:10:00', 'price_source': 'quotes', 'fiscal_year_end': '2026-06-30',
      'pb': 0.42, 'roe_pct': 22.4, 'implied_return_pct': 53.0, 'pe': 2.3, 'div_yield_pct': 28.9, 'payout_pct': 66, 'npl_pct': 0.7,
      'bvps': 2511.9, 'eps': 458.7, 'dps': 305.0, 'mcap': 1.75e9, 'net_profit': 7.59e8, 'total_equity': 4.16e9,
      'extracted_by': 'qwen3.5 · v7', 'document': 'Gadaa Bank Annual Report 2025-26.pdf',
      'checks': 'Equity figure taken from the consolidated statement; verify against the standalone balance sheet.',
      'evidence': [
        {'field': 'net_profit', 'page': 41, 'quote': 'Profit for the year amounted to Birr 759,231 thousand, up 38% on the prior year.'},
        {'field': 'npl_pct', 'page': 12, 'quote': 'The ratio of non-performing loans to total loans stood at 0.70% as at 30 June 2026.'},
      ],
    };
    final value = {
      'symbol': 'GDAB', 'verdict': 'opportunity', 'value': 2609.81, 'buy_below': 1826.86, 'mos_pct': 59.6, 'value_low': 2508.4, 'value_high': 2711.2,
      'methods': [
        {'label': 'Justified P/B', 'value': 2711.2, 'math': 'BVPS × (ROE − g) ÷ (r − g)'},
        {'label': 'Dividend discount', 'value': 2508.4, 'math': 'DPS × (1 + g) ÷ (r − g)'},
      ],
      'checks': [
        {'pass': true, 'label': 'Profitable', 'detail': 'ROE 22.4%'},
        {'pass': true, 'label': 'NPL below ceiling', 'detail': '0.70% ≤ 5%'},
      ],
      'flags': ['Thin trading: wide spreads likely'],
    };
    final c = {
      'row': row,
      'prices': prices,
      'filings': [
        {'category': 'Annual', 'name': 'Gadaa Bank Annual Report 2025-26.pdf', 'bytes': 8.4e6},
        {'category': 'Prospectus', 'name': 'Gadaa Bank Share Offering Prospectus.pdf', 'bytes': 3.1e6},
      ],
      'profile': {
        'Company Name': 'Gadaa Bank S.C.',
        'Website': 'https://www.gadaabank.com.et',
        'Head office': 'Addis Ababa, Ethiopia',
        'profile_url': 'https://esx.et/listed/gdab',
      },
    };

    t.view.physicalSize = Size(width, 830);
    t.view.devicePixelRatio = 1;
    final key = GlobalKey();
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: RepaintBoundary(key: key, child: Scaffold(body: CompanyBody('GDAB', c, value))),
    ));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      final img = await (key.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage();
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File(out.replaceFirst('.png', '_${width.toInt()}.png')).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
  }
}
