// micromark-extension-gfm 3.0.0 index.js gfm() 포팅 — 다섯 확장을 원본 순서로 합쳐 확장 하나로
import '../core.dart';
import 'gfm_autolink_literal.dart';
import 'gfm_footnote.dart';
import 'gfm_strikethrough.dart';
import 'gfm_table.dart';
import 'gfm_task_list_item.dart';

/// `singleTilde`는 gfmStrikethrough 옵션(remark-gfm 기본값과 같게 null = true)
Map<String, Map<int?, Object>> gfm({bool? singleTilde}) => combineAsExtension([
      gfmAutolinkLiteral(),
      gfmFootnote(),
      gfmStrikethrough(singleTilde: singleTilde),
      gfmTable(),
      gfmTaskListItem(),
    ]);

/// micromark-extension-gfm 의 combineExtensions 결과를 확장 하나로 돌려주기 위한 도우미
Map<String, Map<int?, Object>> combineAsExtension(List<Map<String, Map<int?, Object>>> list) =>
    combineExtensions(list).map((k, v) => MapEntry(k, v.map((c, l) => MapEntry(c, l as Object))));
