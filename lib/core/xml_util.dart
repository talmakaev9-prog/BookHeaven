import 'package:xml/xml.dart';

/// Namespace-agnostic helpers (work across xml 6.x and 7.x).
Iterable<XmlElement> descendantsNamed(XmlNode n, String local) =>
    n.descendants.whereType<XmlElement>().where((e) => e.name.local == local);

Iterable<XmlElement> childrenNamed(XmlNode n, String local) =>
    n.children.whereType<XmlElement>().where((e) => e.name.local == local);

XmlElement? firstDescendant(XmlNode n, String local) {
  for (final e in descendantsNamed(n, local)) {
    return e;
  }
  return null;
}

XmlElement? firstChild(XmlNode n, String local) {
  for (final e in childrenNamed(n, local)) {
    return e;
  }
  return null;
}

String? attr(XmlElement e, String local) {
  for (final a in e.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

String textOf(XmlElement? e) => e == null ? '' : e.innerText.trim();

String xmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
