// 하단 힌트 바: 좁은 폭·큰 글자(시스템 글자 크기 2배)에서도 넘치지 않고 「⌘/ 모든 단축키」는 남는다
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/app/hints.dart';
import 'package:woohey_mindmap/app/theme.dart';

void main() {
  for (final key in HintKey.values) {
    testWidgets('360px · textScaler 2.0 — $key 넘침 없음', (t) async {
      t.view.physicalSize = const Size(360, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final state = HintState(key, parentTitle: key == HintKey.pending || key == HintKey.memo ? '아주 긴 부모 노드 제목' : null, extra: const [('F6', '아웃라인으로')]);
      await t.pumpWidget(MaterialApp(
        theme: appTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 640), textScaler: TextScaler.linear(2)),
          child: Scaffold(body: Column(children: [const Spacer(), HintBar(state: state)])),
        ),
      ));
      expect(t.takeException(), isNull);
      if (state.showHelp) expect(find.text(' 모든 단축키'), findsOneWidget);
    });
  }
}
