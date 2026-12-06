import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 极简 Word（.docx）生成：标题、段落、列表、表格。中文用 Word 自带字体显示，不嵌入字体。
sealed class DocBlock {
  const DocBlock();
}

class DocHeading extends DocBlock {
  const DocHeading(this.text, {this.level = 1});

  final String text;

  /// 0 = 文档标题，1 = 一级标题，2 = 二级标题。
  final int level;
}

class DocPara extends DocBlock {
  const DocPara(this.text, {this.bold = false, this.bullet = false, this.small = false, this.color = ''});

  final String text;
  final bool bold;
  final bool bullet;
  final bool small;

  /// 十六进制颜色，例如 666666。
  final String color;
}

class DocTable extends DocBlock {
  const DocTable(this.rows, {this.header = true});

  final List<List<String>> rows;
  final bool header;
}

String _x(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

String _runs(String text, {bool bold = false, bool small = false, String color = ''}) {
  final props = [
    if (bold) '<w:b/>',
    if (color.isNotEmpty) '<w:color w:val="$color"/>',
    if (small) '<w:sz w:val="18"/><w:szCs w:val="18"/>',
  ].join();
  final rpr = props.isEmpty ? '' : '<w:rPr>$props</w:rPr>';
  final lines = text.split('\n');
  final b = StringBuffer();
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) b.write('<w:r>$rpr<w:br/></w:r>');
    b.write('<w:r>$rpr<w:t xml:space="preserve">${_x(lines[i])}</w:t></w:r>');
  }
  return b.toString();
}

String _block(DocBlock blk) => switch (blk) {
  DocHeading(:final text, :final level) =>
    '<w:p><w:pPr><w:pStyle w:val="${level == 0 ? 'Title' : 'Heading$level'}"/></w:pPr>${_runs(text)}</w:p>',
  DocPara(:final text, :final bold, :final bullet, :final small, :final color) =>
    bullet
        ? '<w:p><w:pPr><w:ind w:left="420" w:hanging="300"/></w:pPr>${_runs('•  $text', bold: bold, small: small, color: color)}</w:p>'
        : '<w:p>${_runs(text, bold: bold, small: small, color: color)}</w:p>',
  DocTable(:final rows, :final header) => _table(rows, header),
};

String _table(List<List<String>> rows, bool header) {
  if (rows.isEmpty) return '';
  final cols = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
  final w = (9000 / cols).floor();
  final b = StringBuffer(
    '<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="5000" w:type="pct"/></w:tblPr><w:tblGrid>',
  );
  for (var i = 0; i < cols; i++) {
    b.write('<w:gridCol w:w="$w"/>');
  }
  b.write('</w:tblGrid>');
  for (var r = 0; r < rows.length; r++) {
    final first = header && r == 0;
    b.write('<w:tr>${first ? '<w:trPr><w:tblHeader/></w:trPr>' : ''}');
    for (var c = 0; c < cols; c++) {
      final text = c < rows[r].length ? rows[r][c] : '';
      b.write(
        '<w:tc><w:tcPr><w:tcW w:w="$w" w:type="dxa"/>${first ? '<w:shd w:val="clear" w:color="auto" w:fill="E8EEF7"/>' : ''}</w:tcPr>'
        '<w:p>${_runs(text, bold: first, small: true)}</w:p></w:tc>',
      );
    }
    b.write('</w:tr>');
  }
  b.write('</w:tbl><w:p/>');
  return b.toString();
}

const _contentTypes =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/>'
    '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
    '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
    '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
    '</Types>';

const _rels =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
    '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
    '</Relationships>';

const _docRels =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
    '</Relationships>';

String _style(
  String id,
  String name, {
  required int size,
  bool bold = false,
  String color = '',
  int before = 0,
  int after = 120,
  String basedOn = 'Normal',
}) =>
    '<w:style w:type="paragraph" w:styleId="$id"><w:name w:val="$name"/><w:basedOn w:val="$basedOn"/><w:next w:val="Normal"/><w:qFormat/>'
    '<w:pPr><w:keepNext/><w:spacing w:before="$before" w:after="$after"/>${id.startsWith('Heading') ? '<w:outlineLvl w:val="${int.parse(id.substring(7)) - 1}"/>' : ''}</w:pPr>'
    '<w:rPr>${bold ? '<w:b/><w:bCs/>' : ''}${color.isEmpty ? '' : '<w:color w:val="$color"/>'}<w:sz w:val="$size"/><w:szCs w:val="$size"/></w:rPr></w:style>';

final _styles =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
    '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="等线" w:cs="Calibri"/>'
    '<w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-US" w:eastAsia="zh-CN"/></w:rPr></w:rPrDefault>'
    '<w:pPrDefault><w:pPr><w:spacing w:after="80" w:line="300" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
    '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>'
    '${_style('Title', 'Title', size: 36, bold: true, after: 200)}'
    '${_style('Heading1', 'heading 1', size: 28, bold: true, color: '1F4E99', before: 240)}'
    '${_style('Heading2', 'heading 2', size: 24, bold: true, before: 160)}'
    '<w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:tblPr><w:tblBorders>'
    '<w:top w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/><w:left w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>'
    '<w:bottom w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/><w:right w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>'
    '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/><w:insideV w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>'
    '</w:tblBorders><w:tblCellMar><w:left w:w="80" w:type="dxa"/><w:right w:w="80" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>'
    '</w:styles>';

String _core(String title, DateTime now) =>
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" '
    'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
    '<dc:title>${_x(title)}</dc:title><dc:creator>ResearchNote</dc:creator>'
    '<dcterms:created xsi:type="dcterms:W3CDTF">${now.toUtc().toIso8601String().split('.').first}Z</dcterms:created>'
    '</cp:coreProperties>';

Uint8List buildDocx(List<DocBlock> blocks, {String title = 'ResearchNote', DateTime? now}) {
  final body = blocks.map(_block).join();
  final doc =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$body'
      '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1300" w:bottom="1440" w:left="1300" '
      'w:header="720" w:footer="720" w:gutter="0"/></w:sectPr></w:body></w:document>';
  final a = Archive();
  void add(String name, String text) => a.addFile(ArchiveFile.string(name, text));

  add('[Content_Types].xml', _contentTypes);
  add('_rels/.rels', _rels);
  add('word/_rels/document.xml.rels', _docRels);
  add('word/document.xml', doc);
  add('word/styles.xml', _styles);
  add('docProps/core.xml', _core(title, now ?? DateTime.now()));
  return Uint8List.fromList(ZipEncoder().encodeBytes(a));
}
