// 「내 디자인」: 맵 설정 묶음에 이름을 붙여 이 기기에 저장한다(host_platform loadDesigns·saveDesigns).
import 'dart:convert';

import '../map/deco.dart' show DecoShape;
import '../map/layout.dart' show Connector;
import '../map/map_style.dart';

/// 디자인에 담는 맵 설정(배치·보기 설정은 맵마다 다르므로 뺀다). connector null = 구조 기본
const designKeys = ['theme', 'background', 'font', 'lineWidth', 'dots', 'rainbow', 'topicFill', 'palette', 'connector', 'topicShape'];

class Design {
  final String name;
  final Map<String, Object?> values;
  final bool forNew; // 새 맵에 쓰기(하나만)
  Design(this.name, Map<String, Object?> values, {this.forNew = false}) : values = _clean(values);

  Design copyWith({String? name, bool? forNew}) => Design(name ?? this.name, values, forNew: forNew ?? this.forNew);

  /// 저장된 값은 믿지 않는다: 모르는 값은 기본으로
  static Map<String, Object?> _clean(Map<String, Object?> v) {
    final st = MapStyle.parse(v);
    return {
      for (final k in designKeys)
        k: switch (k) {
          'connector' => Connector.byName(v[k])?.name,
          'topicShape' => (DecoShape.values.where((x) => x.name == v[k]).firstOrNull ?? DecoShape.rect).name,
          _ => st.valueOf(k),
        },
    };
  }
}

String encodeDesigns(List<Design> l) => jsonEncode([for (final d in l) {'name': d.name, 'values': d.values, if (d.forNew) 'forNew': true}]);

/// 읽지 못하는 글이면 빈 목록
List<Design> decodeDesigns(String? json) {
  if (json == null) return [];
  try {
    return [
      for (final e in jsonDecode(json) as List)
        if (e is Map && e['name'] is String && e['values'] is Map) Design(e['name'] as String, {...(e['values'] as Map).cast<String, Object?>()}, forNew: e['forNew'] == true),
    ];
  } catch (_) {
    return [];
  }
}
