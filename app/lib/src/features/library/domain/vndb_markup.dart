// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// VNDB description markup: `[b]`, `[i]`, `[url=...]` and `[spoiler]`,
/// nestable. An unclosed or unknown tag renders as literal text.
sealed class MarkupNode {
  const MarkupNode();
}

/// Plain text.
class TextNode extends MarkupNode {
  const TextNode(this.text);

  final String text;
}

/// Bold block.
class BoldNode extends MarkupNode {
  const BoldNode(this.children);

  final List<MarkupNode> children;
}

/// Italic block.
class ItalicNode extends MarkupNode {
  const ItalicNode(this.children);

  final List<MarkupNode> children;
}

/// Link block with its target url.
class LinkNode extends MarkupNode {
  const LinkNode(this.url, this.children);

  final String url;
  final List<MarkupNode> children;
}

/// Spoiler block, hidden until tapped.
class SpoilerNode extends MarkupNode {
  const SpoilerNode(this.children);

  final List<MarkupNode> children;
}

enum _TagKind { bold, italic, url, spoiler }

String _closeTag(_TagKind kind) => switch (kind) {
      _TagKind.bold => '[/b]',
      _TagKind.italic => '[/i]',
      _TagKind.url => '[/url]',
      _TagKind.spoiler => '[/spoiler]',
    };

MarkupNode _nodeFor(_TagKind kind, String? arg, List<MarkupNode> children) =>
    switch (kind) {
      _TagKind.bold => BoldNode(children),
      _TagKind.italic => ItalicNode(children),
      _TagKind.url => LinkNode(arg ?? '', children),
      _TagKind.spoiler => SpoilerNode(children),
    };

/// Parses one tag at [start] (which holds '['). Returns the kind, url arg and
/// total tag length, or null when the brackets hold no supported tag.
(_TagKind, String?, int)? _parseOpenTag(String s, int start) {
  final end = s.indexOf(']', start + 1);
  if (end < 0) return null;
  final body = s.substring(start + 1, end);
  final length = end - start + 1;
  switch (body) {
    case 'b':
      return (_TagKind.bold, null, length);
    case 'i':
      return (_TagKind.italic, null, length);
    case 'spoiler':
      return (_TagKind.spoiler, null, length);
  }
  if (body.startsWith('url=')) {
    final url = body.substring(4);
    if (url.isNotEmpty) return (_TagKind.url, url, length);
  }
  return null;
}

class _Parser {
  static const int _maxDepth = 32;

  _Parser(this.s);

  final String s;

  (List<MarkupNode>, int, bool) parseNodes(
    int pos,
    String? closer, {
    int depth = 0,
    Set<String> outerClosers = const {},
  }) {
    final nodes = <MarkupNode>[];
    final text = StringBuffer();
    void flushText() {
      if (text.isNotEmpty) {
        nodes.add(TextNode(text.toString()));
        text.clear();
      }
    }

    while (pos < s.length) {
      if (closer != null && s.startsWith(closer, pos)) {
        flushText();
        return (nodes, pos + closer.length, true);
      }
      if (outerClosers.any((outer) => s.startsWith(outer, pos))) {
        flushText();
        return (nodes, pos, false);
      }
      if (s[pos] != '[') {
        text.write(s[pos]);
        pos++;
        continue;
      }
      final open = depth < _maxDepth ? _parseOpenTag(s, pos) : null;
      if (open == null) {
        // Not a known tag (or past depth limit): only the bracket is literal,
        // so an inner known tag (e.g. in "[From [url=..]..[/url]]") still parses.
        text.write('[');
        pos++;
        continue;
      }
      final (kind, arg, length) = open;
      final nextOuter = closer == null ? outerClosers : {...outerClosers, closer};
      final (children, next, closed) = parseNodes(
        pos + length,
        _closeTag(kind),
        depth: depth + 1,
        outerClosers: nextOuter,
      );
      if (!closed) {
        // Leave only the unclosed opening tag as literal text, keeping any
        // parsed children (such as a valid [spoiler]...[/spoiler] after it).
        text.write(s.substring(pos, pos + length));
        var start = 0;
        if (children.isNotEmpty && children.first is TextNode) {
          text.write((children.first as TextNode).text);
          start = 1;
        }
        flushText();
        for (var i = start; i < children.length; i++) {
          nodes.add(children[i]);
        }
        pos = next;
        continue;
      }
      flushText();
      nodes.add(_nodeFor(kind, arg, children));
      pos = next;
    }
    flushText();
    return (nodes, pos, false);
  }
}

/// Parses VNDB markup into a node tree.
List<MarkupNode> parseVndbMarkup(String text) =>
    _Parser(text).parseNodes(0, null).$1;

String vndbPlainText(String text) {
  String plain(MarkupNode node) => switch (node) {
    TextNode(:final text) => text,
    BoldNode(:final children) ||
    ItalicNode(:final children) ||
    LinkNode(:final children) ||
    SpoilerNode(:final children) => children.map(plain).join(),
  };
  return parseVndbMarkup(text).map(plain).join();
}

bool isOpenableUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https';
}

/// Renders [parseVndbMarkup] output as text. Links open in the system browser;
/// spoilers paint as a solid block until tapped.
class VndbMarkupText extends StatefulWidget {
  const VndbMarkupText({super.key, required this.text});

  final String text;

  @override
  State<VndbMarkupText> createState() => _VndbMarkupTextState();
}

class _VndbMarkupTextState extends State<VndbMarkupText> {
  final _revealed = <int>{};
  final _recognizers = <GestureRecognizer>[];

  @override
  void didUpdateWidget(VndbMarkupText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _revealed.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _tapRecognizer(VoidCallback onTap) {
    final recognizer = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(recognizer);
    return recognizer;
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final colorScheme = Theme.of(context).colorScheme;
    var spoilerIndex = 0;
    // Only the deepest span's recognizer fires, so styles and taps flatten
    // onto the leaf spans. A hidden spoiler's reveal tap wins over a link
    // inside it: the first tap reveals, the next opens the link.
    TextSpan spanFor(
      MarkupNode node,
      TextStyle? style,
      TapGestureRecognizer? recognizer, {
      bool hiddenSpoiler = false,
    }) {
      TextStyle merged(TextStyle add) =>
          style == null ? add : style.merge(add);
      switch (node) {
        case TextNode(:final text):
          return TextSpan(
              text: text, style: style, recognizer: recognizer);
        case BoldNode(:final children):
          return TextSpan(children: [
            for (final child in children)
              spanFor(
                child,
                merged(const TextStyle(fontWeight: FontWeight.bold)),
                recognizer,
                hiddenSpoiler: hiddenSpoiler,
              ),
          ]);
        case ItalicNode(:final children):
          return TextSpan(children: [
            for (final child in children)
              spanFor(
                child,
                merged(const TextStyle(fontStyle: FontStyle.italic)),
                recognizer,
                hiddenSpoiler: hiddenSpoiler,
              ),
          ]);
        case LinkNode(:final url, :final children):
          if (hiddenSpoiler) {
            return TextSpan(children: [
              for (final child in children)
                spanFor(child, style, recognizer, hiddenSpoiler: true),
            ]);
          }
          return TextSpan(children: [
            for (final child in children)
              spanFor(
                child,
                merged(TextStyle(
                  color: colorScheme.primary,
                  decoration: TextDecoration.underline,
                )),
                _tapRecognizer(() {
                  if (!isOpenableUrl(url)) return;
                  final uri = Uri.tryParse(url);
                  if (uri != null) {
                    launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                }),
              ),
          ]);
        case SpoilerNode(:final children):
          final index = spoilerIndex++;
          if (hiddenSpoiler) {
            return TextSpan(children: [
              for (final child in children)
                spanFor(child, style, recognizer, hiddenSpoiler: true),
            ]);
          }
          if (_revealed.contains(index)) {
            return TextSpan(children: [
              for (final child in children)
                spanFor(
                  child,
                  style,
                  recognizer,
                  hiddenSpoiler: false,
                ),
            ]);
          }
          final hidden = colorScheme.onSurface;
          return TextSpan(children: [
            for (final child in children)
              spanFor(
                child,
                merged(TextStyle(color: hidden, backgroundColor: hidden)),
                _tapRecognizer(() => setState(() => _revealed.add(index))),
                hiddenSpoiler: true,
              ),
          ]);
      }
    }

    final nodes = parseVndbMarkup(widget.text);
    return Text.rich(
      TextSpan(children: [
        for (final node in nodes) spanFor(node, null, null),
      ]),
    );
  }
}
