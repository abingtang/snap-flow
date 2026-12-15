import Foundation

/// 访达「新建文件」的内置类型。`quick` 是常驻菜单的默认勾选；偏好设置可以改。
/// 存储面板里的格式列表包含全部内置类型。链接里只传 `id`，不传扩展名。
struct FinderMenuFileKind: Equatable, Sendable, Identifiable {
    var id: String
    /// 扩展菜单里的英文字符串键。存储面板显示 `ext`。
    var menuTitleKey: String
    var ext: String
    /// 默认出现在右键子菜单里，一点就创建。
    var quick: Bool
}

struct FinderMenuCustomFileType: Equatable, Sendable, Identifiable {
    var id: String
    var ext: String
    /// 为假时不进右键菜单，存储面板里仍可选。
    var resident: Bool = true
}

/// 右键菜单和存储面板共用的一项。自定义类型的 `id` 是偏好里的标识，不是扩展名。
enum FinderMenuCreatable: Equatable, Sendable, Identifiable {
    case builtin(FinderMenuFileKind)
    case custom(FinderMenuCustomFileType)

    var id: String {
        switch self {
        case .builtin(let kind): kind.id
        case .custom(let type): type.id
        }
    }

    var ext: String {
        switch self {
        case .builtin(let kind): kind.ext
        case .custom(let type): type.ext
        }
    }
}

enum FinderMenuFileKinds {
    static let all: [FinderMenuFileKind] = [
        FinderMenuFileKind(id: "txt", menuTitleKey: "TXT", ext: "txt", quick: true),
        FinderMenuFileKind(id: "rtf", menuTitleKey: "RTF", ext: "rtf", quick: true),
        FinderMenuFileKind(id: "xml", menuTitleKey: "XML", ext: "xml", quick: true),
        FinderMenuFileKind(id: "docx", menuTitleKey: "Word", ext: "docx", quick: true),
        FinderMenuFileKind(id: "xlsx", menuTitleKey: "Excel", ext: "xlsx", quick: true),
        FinderMenuFileKind(id: "pptx", menuTitleKey: "PPT", ext: "pptx", quick: true),
        FinderMenuFileKind(id: "wps", menuTitleKey: "WPS Writer", ext: "wps", quick: true),
        FinderMenuFileKind(id: "et", menuTitleKey: "WPS Spreadsheets", ext: "et", quick: true),
        FinderMenuFileKind(id: "dps", menuTitleKey: "WPS Presentation", ext: "dps", quick: true),
        FinderMenuFileKind(id: "pages", menuTitleKey: "Pages", ext: "pages", quick: false),
        FinderMenuFileKind(id: "numbers", menuTitleKey: "Numbers", ext: "numbers", quick: false),
        FinderMenuFileKind(id: "key", menuTitleKey: "Keynote", ext: "key", quick: false),
        FinderMenuFileKind(id: "ai", menuTitleKey: "AI", ext: "ai", quick: false),
        FinderMenuFileKind(id: "psd", menuTitleKey: "PSD", ext: "psd", quick: false),
        FinderMenuFileKind(id: "md", menuTitleKey: "Markdown", ext: "md", quick: false),
    ]

    static var quick: [FinderMenuFileKind] { all.filter(\.quick) }

    static func kind(id: String) -> FinderMenuFileKind? {
        all.first { $0.id == id }
    }

    static func defaultFilename(ext: String, language: String) -> String {
        let stem = language == "en" ? "Untitled" : "未命名"
        return "\(stem).\(ext)"
    }

    static func defaultFilename(for kind: FinderMenuFileKind) -> String {
        defaultFilename(ext: kind.ext, language: FinderMenuLanguage.code())
    }
}

enum FinderMenuFileContent {
    static func bytes(for kind: FinderMenuFileKind) -> Data {
        switch kind.id {
        case "rtf":
            return Data("{\\rtf1\\ansi\\deff0}\n".utf8)
        case "xml":
            return Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n".utf8)
        case "docx", "wps":
            return StoredZip.data(items: wordDocument())
        case "xlsx", "et":
            return StoredZip.data(items: workbook())
        case "pptx", "dps":
            return StoredZip.data(items: presentation())
        default:
            return Data()
        }
    }

    private static func wordDocument() -> [StoredZip.Item] {
        [
            item("[Content_Types].xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
            </Types>
            """),
            item("_rels/.rels", relationships([("rId1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument", "word/document.xml")])),
            item("word/document.xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p/></w:body></w:document>
            """),
        ]
    }

    private static func workbook() -> [StoredZip.Item] {
        [
            item("[Content_Types].xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
            <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
            </Types>
            """),
            item("_rels/.rels", relationships([("rId1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument", "xl/workbook.xml")])),
            item("xl/workbook.xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>
            """),
            item("xl/_rels/workbook.xml.rels", relationships([("rId1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet", "worksheets/sheet1.xml")])),
            item("xl/worksheets/sheet1.xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData/></worksheet>
            """),
        ]
    }

    private static func presentation() -> [StoredZip.Item] {
        [
            item("[Content_Types].xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            <Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
            <Override PartName="/ppt/slides/slide1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>
            <Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>
            <Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>
            <Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>
            </Types>
            """),
            item("_rels/.rels", relationships([("rId1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument", "ppt/presentation.xml")])),
            item("ppt/presentation.xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
            <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
            <p:sldIdLst><p:sldId id="256" r:id="rId2"/></p:sldIdLst>
            <p:sldSz cx="9144000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/>
            </p:presentation>
            """),
            item("ppt/_rels/presentation.xml.rels", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>
            <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/>
            </Relationships>
            """),
            item("ppt/slides/slide1.xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
            <p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>
            <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>
            </p:sld>
            """),
            item("ppt/slides/_rels/slide1.xml.rels", relationships([("rId1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout", "../slideLayouts/slideLayout1.xml")])),
            item("ppt/slideLayouts/slideLayout1.xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sldLayout xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" type="blank">
            <p:cSld name="Blank"><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>
            <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>
            </p:sldLayout>
            """),
            item("ppt/slideLayouts/_rels/slideLayout1.xml.rels", relationships([("rId1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster", "../slideMasters/slideMaster1.xml")])),
            item("ppt/slideMasters/slideMaster1.xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sldMaster xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
            <p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>
            <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
            <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>
            </p:sldMaster>
            """),
            item("ppt/slideMasters/_rels/slideMaster1.xml.rels", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
            <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/>
            </Relationships>
            """),
            item("ppt/theme/theme1.xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Office">
            <a:themeElements>
            <a:clrScheme name="Office"><a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1><a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="1F497D"/></a:dk2><a:lt2><a:srgbClr val="EEECE1"/></a:lt2><a:accent1><a:srgbClr val="4F81BD"/></a:accent1><a:accent2><a:srgbClr val="C0504D"/></a:accent2><a:accent3><a:srgbClr val="9BBB59"/></a:accent3><a:accent4><a:srgbClr val="8064A2"/></a:accent4><a:accent5><a:srgbClr val="4BACC6"/></a:accent5><a:accent6><a:srgbClr val="F79646"/></a:accent6><a:hlink><a:srgbClr val="0000FF"/></a:hlink><a:folHlink><a:srgbClr val="800080"/></a:folHlink></a:clrScheme>
            <a:fontScheme name="Office"><a:majorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont><a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme>
            <a:fmtScheme name="Office"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst><a:lnStyleLst><a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme>
            </a:themeElements>
            </a:theme>
            """),
        ]
    }

    private static func relationships(_ rows: [(id: String, type: String, target: String)]) -> String {
        let body = rows.map { row in
            #"<Relationship Id="\#(row.id)" Type="\#(row.type)" Target="\#(row.target)"/>"#
        }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        \(body)
        </Relationships>
        """
    }

    private static func item(_ path: String, _ xml: String) -> StoredZip.Item {
        StoredZip.Item(path: path, data: Data(xml.utf8))
    }
}

/// 不压缩的 ZIP。Office 文档只是一组 XML，存储法就能打开。
enum StoredZip {
    struct Item: Equatable, Sendable {
        var path: String
        var data: Data
    }

    static func data(items: [Item]) -> Data {
        var local = Data()
        var central = Data()
        for item in items {
            let name = Data(item.path.utf8)
            let crc = ZipCRC.checksum(item.data)
            let size = UInt32(item.data.count)
            let nameLength = UInt16(name.count)
            let offset = UInt32(local.count)
            local.append(localHeader(name: name, crc: crc, size: size, nameLength: nameLength))
            local.append(item.data)
            central.append(centralHeader(name: name, crc: crc, size: size, nameLength: nameLength, offset: offset))
        }
        let centralStart = UInt32(local.count)
        var archive = local
        archive.append(central)
        archive.append(endRecord(count: UInt16(items.count), centralSize: UInt32(central.count), centralStart: centralStart))
        return archive
    }

    private static func localHeader(name: Data, crc: UInt32, size: UInt32, nameLength: UInt16) -> Data {
        var data = Data()
        data.append(le32(0x0403_4B50))
        data.append(le16(20))
        data.append(le16(1 << 11))
        data.append(le16(0))
        data.append(le16(0))
        data.append(le16(0))
        data.append(le32(crc))
        data.append(le32(size))
        data.append(le32(size))
        data.append(le16(nameLength))
        data.append(le16(0))
        data.append(name)
        return data
    }

    private static func centralHeader(name: Data, crc: UInt32, size: UInt32, nameLength: UInt16, offset: UInt32) -> Data {
        var data = Data()
        data.append(le32(0x0201_4B50))
        data.append(le16(20))
        data.append(le16(20))
        data.append(le16(1 << 11))
        data.append(le16(0))
        data.append(le16(0))
        data.append(le16(0))
        data.append(le32(crc))
        data.append(le32(size))
        data.append(le32(size))
        data.append(le16(nameLength))
        data.append(le16(0))
        data.append(le16(0))
        data.append(le16(0))
        data.append(le16(0))
        data.append(le32(0))
        data.append(le32(offset))
        data.append(name)
        return data
    }

    private static func endRecord(count: UInt16, centralSize: UInt32, centralStart: UInt32) -> Data {
        var data = Data()
        data.append(le32(0x0605_4B50))
        data.append(le16(0))
        data.append(le16(0))
        data.append(le16(count))
        data.append(le16(count))
        data.append(le32(centralSize))
        data.append(le32(centralStart))
        data.append(le16(0))
        return data
    }

    private static func le16(_ value: UInt16) -> Data {
        Data([UInt8(value & 0xFF), UInt8(value >> 8)])
    }

    private static func le32(_ value: UInt32) -> Data {
        Data([
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF),
        ])
    }
}

private enum ZipCRC {
    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }
}
