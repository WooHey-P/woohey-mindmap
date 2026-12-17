/// woohey-mindmap 코어(순수 Dart).
library;

export 'src/core/clip.dart' show copySubtree, readClip, outlineToList, pasteAsChildren, Clip, ClipLine, ClipNodes, ClipReject;
export 'src/core/errors.dart';
export 'src/core/expect.dart' show M, Defs, model, titleKey, noteKey, expectTree, bad;
export 'src/core/ops.dart'
    show
        Target,
        Reject,
        applyEdits,
        shiftLines,
        verbatim,
        subtreeBlocks,
        titleText,
        titleLines,
        escList,
        escHeading,
        input,
        bodyStart,
        render,
        ownTarget,
        decide,
        place,
        guard,
        renameTitle,
        setNote,
        insertChild,
        insertSibling,
        siblingRange,
        remove,
        moveTo,
        moveSibling,
        indent,
        outdent,
        insertParent,
        sibOf,
        runOp;
export 'src/core/parse.dart' show mdast, parse, lineStart, colAt, firstWins, synthDefs, brTag, headTask;
export 'src/core/text.dart';
export 'src/core/tree.dart';
export 'src/core/verify.dart';
export 'src/doc/session.dart' hide fnv;
export 'src/doc/doc_session.dart';
export 'src/doc/range.dart';
export 'src/doc/cm/change_set.dart';
export 'src/doc/cm/history.dart' hide undo, redo; // 이력 명령은 commands.dart의 undo(s)·redo(s)로
export 'src/file/backup.dart';
export 'src/file/names.dart';
export 'src/note/note_text.dart';
