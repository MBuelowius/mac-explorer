// Copyright(c) Files Community
// Licensed under the MIT License.

import AVFoundation
import CoreServices
import Foundation
import ImageIO
import UniformTypeIdentifiers

// macOS: upstream's ObservableObject with WinUI value converters -> a Sendable value the preview models build off the
// main actor. The pane formats valueText each time it draws, which keeps dates current as upstream's refresh timer does.
struct FileProperty: Sendable {
    var nameResource: String?
    var property: String?
    var id: String?
    var displayFunctionName: String?
    var value: (any Sendable)?
    // The properties window's Details page lists properties under their section; there a property can be edited.
    var sectionResource: String?
    var isReadOnly = true
    var modified = false

    var name: String { (nameResource ?? "").getLocalizedResource() }

    @MainActor
    var valueText: String? {
        guard let value else { return nil }
        if let displayFunctionName, let display = Self.displayFuncs[displayFunctionName] { return display(value) }
        switch value {
        case let date as Date:
            return (Ioc.default.getService(IDateTimeFormatter.self) ?? SystemDateTimeFormatter()).toLongLabel(date)
        case let strings as [String]:
            return strings.joined(separator: "; ")
        case let number as Double:
            return number.formatted(.number.grouping(.never))
        default:
            return "\(value)"
        }
    }

    // Since you can't serialize lambdas from a json file, define them here.
    // macOS: Windows reports durations in 100 ns ticks and frame rates in frames per 1000 s; Spotlight and AVFoundation
    // give seconds and frames per second, so FormatDuration takes seconds and DivideBy1000 is not needed.
    static let displayFuncs: [String: @Sendable (any Sendable) -> String?] = [
        "FormatDuration": { ($0 as? Double).map(timeSpanToString) },
        "AddF": { ($0 as? Double).map { "f/\($0.formatted(.number.grouping(.never)))" } },
        "AddISO": { ($0 as? Double).map { "ISO-\(Int($0))" } },
        "RoundDouble": { ($0 as? Double).map { "\(Int($0.rounded()))" } },
        "UnitMM": { ($0 as? Double).map { "\($0.formatted(.number.grouping(.never))) mm" } },
        "FormatEncodingBitrate": { ($0 as? Double).map(formatEncodingBitrate) }
    ]

    static func timeSpanToString(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return String(format: "%02d:%02d:%02d", hours, minutes, rest)
    }

    static func formatEncodingBitrate(_ bitsPerSecond: Double) -> String {
        let sizes = ["bps", "kbps", "Mbps", "Gbps"]
        let order = bitsPerSecond < 1 ? 0 : min(sizes.count - 1, Int(log(bitsPerSecond) / log(1000)))
        let readable = bitsPerSecond / pow(1000, Double(order))
        return "\(readable.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))) \(sizes[order])"
    }

    // macOS: PropertiesInformation.json's preview pane entries, in their Index order, without the Windows-only ones
    // (protection type, placeholder status, provider style) that no Mac metadata source fills.
    static let previewPaneProperties: [FileProperty] = [
        .init(nameResource: "Address", id: "address"),
        .init(nameResource: "PropertyBitDepth", property: "System.Image.BitDepth"),
        .init(nameResource: "PropertyDimensions", property: "System.Image.Dimensions"),
        .init(nameResource: "PropertyHorizontalResolution", property: "System.Image.HorizontalResolution", displayFunctionName: "RoundDouble"),
        .init(nameResource: "PropertyVerticalResolution", property: "System.Image.VerticalResolution", displayFunctionName: "RoundDouble"),
        .init(nameResource: "PropertyColorSpace", property: "System.Image.ColorSpace"),
        .init(nameResource: "PropertyLongitudeDecimal", property: "System.GPS.LongitudeDecimal"),
        .init(nameResource: "PropertyLatitudeDecimal", property: "System.GPS.LatitudeDecimal"),
        .init(nameResource: "PropertyAltitude", property: "System.GPS.Altitude"),
        .init(nameResource: "PropertyCameraManufacturer", property: "System.Photo.CameraManufacturer"),
        .init(nameResource: "PropertyCameraModel", property: "System.Photo.CameraModel"),
        .init(nameResource: "PropertyExposureTime", property: "System.Photo.ExposureTime"),
        .init(nameResource: "PropertyFocalLength", property: "System.Photo.FocalLength", displayFunctionName: "UnitMM"),
        .init(nameResource: "PropertyAperture", property: "System.Photo.FNumber", displayFunctionName: "AddF"),
        .init(nameResource: "PropertyISO", property: "System.Photo.ISOSpeed", displayFunctionName: "AddISO"),
        .init(nameResource: "PropertyAlbumTitle", property: "System.Music.AlbumTitle"),
        .init(nameResource: "ContributingArtist", property: "System.Music.Artist"),
        .init(nameResource: "PropertyComposer", property: "System.Music.Composer"),
        .init(nameResource: "PropertyGenre", property: "System.Music.Genre"),
        .init(nameResource: "PropertyTrackNumber", property: "System.Music.TrackNumber"),
        .init(nameResource: "PropertyEncodingBitrate", property: "System.Audio.EncodingBitrate", displayFunctionName: "FormatEncodingBitrate"),
        .init(nameResource: "PropertyEncodingBitrate", property: "System.Video.EncodingBitrate", displayFunctionName: "FormatEncodingBitrate"),
        .init(nameResource: "PropertyDuration", property: "System.Media.Duration", displayFunctionName: "FormatDuration"),
        .init(nameResource: "PropertyFrameWidth", property: "System.Video.FrameWidth"),
        .init(nameResource: "PropertyFrameHeight", property: "System.Video.FrameHeight"),
        .init(nameResource: "PropertyPublisher", property: "System.Media.Publisher"),
        .init(nameResource: "PropertyYear", property: "System.Media.Year"),
        .init(nameResource: "PropertyContributor", property: "System.Document.Contributor"),
        .init(nameResource: "PropertyFrameRate", property: "System.Video.FrameRate"),
        .init(nameResource: "PropertyRatingText", property: "System.RatingText"),
        .init(nameResource: "PropertyParsingPath", property: "System.ParsingPath"),
        // macOS: the pane also lists the kind and size, which Finder's Get Info shows first and upstream leaves to Properties.
        .init(nameResource: "PropertyItemTypeText", property: "System.ItemTypeText"),
        .init(nameResource: "Size", property: "System.Size"),
        .init(nameResource: "PropertyTitle", property: "System.Title"),
        .init(nameResource: "PropertySubject", property: "System.Subject"),
        .init(nameResource: "PropertyComment", property: "System.Comment"),
        .init(nameResource: "PropertyDateCreated", property: "System.DateCreated"),
        .init(nameResource: "PropertyDateTaken", property: "System.Photo.DateTaken"),
        .init(nameResource: "PropertyDateModified", property: "System.DateModified"),
        .init(nameResource: "PropertyCompany", property: "System.Company"),
        .init(nameResource: "PropertyCopyright", property: "System.Copyright"),
        .init(nameResource: "PropertyLanguage", property: "System.Language"),
        .init(nameResource: "PropertyFileVersion", property: "System.FileVersion"),
        .init(nameResource: "FileTags", id: "filetag")
    ]

    // PropertiesInformation.json's Details page entries, in file order.
    // macOS: entries that only the Windows property system fills (trademarks, frame count, protection type, DRM and
    // series fields, word/line/paragraph counts, editing time, template, placeholder status) are left out, as no Mac
    // metadata source reports them. Of the editable ones, only the Finder comment can be written on macOS (#22).
    static let detailsPageProperties: [FileProperty] = {
        func p(_ name: String, _ property: String?, _ section: String, display: String? = nil, id: String? = nil,
               editable: Bool = false) -> FileProperty {
            FileProperty(nameResource: name, property: property, id: id, displayFunctionName: display,
                         sectionResource: section, isReadOnly: !editable)
        }
        return [
            p("PropertyItemName", "System.ItemNameDisplay", "General"),
            p("PropertyParsingPath", "System.ParsingPath", "General"),
            p("PropertyItemTypeText", "System.ItemTypeText", "General"),
            p("PropertyDateCreated", "System.DateCreated", "General"),
            p("PropertyDateModified", "System.DateModified", "General"),
            p("PropertyFileOwner", "System.FileOwner", "General"),
            p("FileTags", "Files.Tags", "General", id: "filetag"),
            p("PropertyRatingText", "System.RatingText", "Description"),
            p("PropertyTitle", "System.Title", "Description"),
            p("PropertySubject", "System.Subject", "Description"),
            p("PropertyComment", "System.Comment", "Description", editable: true),
            p("PropertyCopyright", "System.Copyright", "Description"),
            p("PropertyLanguage", "System.Language", "Description"),
            p("PropertyFileVersion", "System.FileVersion", "Description"),
            p("PropertyFileDescription", "System.FileDescription", "Description"),
            p("PropertyCompany", "System.Company", "Description"),
            p("PropertyDuration", "System.Media.Duration", "PropertySectionMedia", display: "FormatDuration"),
            p("PropertyDateReleased", "System.Media.DateReleased", "PropertySectionMedia"),
            p("PropertyProducer", "System.Media.Producer", "PropertySectionMedia"),
            p("PropertyPublisher", "System.Media.Publisher", "PropertySectionMedia"),
            p("PropertyYear", "System.Media.Year", "PropertySectionMedia"),
            p("PropertyChannelCount", "System.Audio.ChannelCount", "PropertySectionAudio"),
            p("PropertyEncodingBitrate", "System.Audio.EncodingBitrate", "PropertySectionAudio", display: "FormatEncodingBitrate"),
            p("PropertyFormat", "System.Audio.Format", "PropertySectionAudio"),
            p("PropertySampleRate", "System.Audio.SampleRate", "PropertySectionAudio"),
            p("Artist", "System.Music.DisplayArtist", "PropertySectionAudio"),
            p("PropertyAlbumTitle", "System.Music.AlbumTitle", "PropertySectionAudio"),
            p("ContributingArtist", "System.Music.Artist", "PropertySectionAudio"),
            p("PropertyBeatsPerMinute", "System.Music.BeatsPerMinute", "PropertySectionAudio"),
            p("PropertyComposer", "System.Music.Composer", "PropertySectionAudio"),
            p("Conductor", "System.Music.Conductor", "PropertySectionAudio"),
            p("PropertyGenre", "System.Music.Genre", "PropertySectionAudio"),
            p("PropertyTrackNumber", "System.Music.TrackNumber", "PropertySectionAudio"),
            p("PropertyBitDepth", "System.Image.BitDepth", "PropertySectionImage"),
            p("PropertyDimensions", "System.Image.Dimensions", "PropertySectionImage"),
            p("PropertyHorizontalSize", "System.Image.HorizontalSize", "PropertySectionImage"),
            p("PropertyVerticalSize", "System.Image.VerticalSize", "PropertySectionImage"),
            p("PropertyHorizontalResolution", "System.Image.HorizontalResolution", "PropertySectionImage", display: "RoundDouble"),
            p("PropertyVerticalResolution", "System.Image.VerticalResolution", "PropertySectionImage", display: "RoundDouble"),
            p("PropertyColorSpace", "System.Image.ColorSpace", "PropertySectionImage"),
            p("PropertyLongitudeDecimal", "System.GPS.LongitudeDecimal", "PropertySectionImage"),
            p("PropertyLatitudeDecimal", "System.GPS.LatitudeDecimal", "PropertySectionImage"),
            p("PropertyAltitude", "System.GPS.Altitude", "PropertySectionImage"),
            p("PropertyDateTaken", "System.Photo.DateTaken", "PropertySectionImage"),
            p("PropertyCameraManufacturer", "System.Photo.CameraManufacturer", "PropertySectionImage"),
            p("PropertyCameraModel", "System.Photo.CameraModel", "PropertySectionImage"),
            p("PropertyExposureTime", "System.Photo.ExposureTime", "PropertySectionImage"),
            p("PropertyFocalLength", "System.Photo.FocalLength", "PropertySectionImage", display: "UnitMM"),
            p("PropertyAperture", "System.Photo.FNumber", "PropertySectionImage", display: "AddF"),
            p("PropertyISO", "System.Photo.ISOSpeed", "PropertySectionImage", display: "AddISO"),
            p("PropertyFrameRate", "System.Video.FrameRate", "PropertySectionVideo"),
            p("PropertyEncodingBitrate", "System.Video.EncodingBitrate", "PropertySectionVideo", display: "FormatEncodingBitrate"),
            p("Compression", "System.Video.Compression", "PropertySectionVideo"),
            p("PropertyFrameWidth", "System.Video.FrameWidth", "PropertySectionVideo"),
            p("PropertyFrameHeight", "System.Video.FrameHeight", "PropertySectionVideo"),
            p("PropertyOrientation", "System.Video.Orientation", "PropertySectionVideo"),
            p("PropertyContributor", "System.Document.Contributor", "Document"),
            p("PropertyLastAuthor", "System.Document.LastAuthor", "Document"),
            p("PropertyVersion", "System.Document.Version", "Document"),
            p("PropertyPageCount", "System.Document.PageCount", "Document")
        ]
    }()

    // macOS: Windows property system keys -> Spotlight attributes.
    private static let spotlightAttributes: [String: String] = [
        "System.ItemNameDisplay": "kMDItemDisplayName",
        "Files.Tags": "kMDItemUserTags",
        "System.FileDescription": "kMDItemDescription",
        "System.Media.DateReleased": "kMDItemContentCreationDate",
        "System.Media.Producer": "kMDItemProducer",
        "System.Audio.ChannelCount": "kMDItemAudioChannelCount",
        "System.Audio.Format": "kMDItemCodecs",
        "System.Audio.SampleRate": "kMDItemAudioSampleRate",
        "System.Music.DisplayArtist": "kMDItemAuthors",
        "System.Music.BeatsPerMinute": "kMDItemTempo",
        "System.Music.Conductor": "kMDItemConductor",
        "System.Image.HorizontalSize": "kMDItemPixelWidth",
        "System.Image.VerticalSize": "kMDItemPixelHeight",
        "System.Video.Compression": "kMDItemCodecs",
        "System.Video.Orientation": "kMDItemOrientation",
        "System.Document.LastAuthor": "kMDItemEditors",
        "System.Document.Version": "kMDItemVersion",
        "System.Document.PageCount": "kMDItemNumberOfPages",
        "System.Image.BitDepth": "kMDItemBitsPerSample",
        "System.Image.HorizontalResolution": "kMDItemResolutionWidthDPI",
        "System.Image.VerticalResolution": "kMDItemResolutionHeightDPI",
        "System.Image.ColorSpace": "kMDItemColorSpace",
        "System.GPS.LongitudeDecimal": "kMDItemLongitude",
        "System.GPS.LatitudeDecimal": "kMDItemLatitude",
        "System.GPS.Altitude": "kMDItemAltitude",
        "System.Photo.CameraManufacturer": "kMDItemAcquisitionMake",
        "System.Photo.CameraModel": "kMDItemAcquisitionModel",
        "System.Photo.ExposureTime": "kMDItemExposureTimeSeconds",
        "System.Photo.FocalLength": "kMDItemFocalLength",
        "System.Photo.FNumber": "kMDItemFNumber",
        "System.Photo.ISOSpeed": "kMDItemISOSpeed",
        "System.Music.AlbumTitle": "kMDItemAlbum",
        "System.Music.Artist": "kMDItemAuthors",
        "System.Music.Composer": "kMDItemComposer",
        "System.Music.Genre": "kMDItemMusicalGenre",
        "System.Music.TrackNumber": "kMDItemAudioTrackNumber",
        "System.Media.Duration": "kMDItemDurationSeconds",
        "System.Media.Publisher": "kMDItemPublishers",
        "System.Media.Year": "kMDItemRecordingYear",
        "System.Document.Contributor": "kMDItemContributors",
        "System.RatingText": "kMDItemStarRating",
        "System.Title": "kMDItemTitle",
        "System.Subject": "kMDItemHeadline",
        "System.Comment": "kMDItemFinderComment",
        "System.Company": "kMDItemOrganizations",
        "System.Copyright": "kMDItemCopyright",
        "System.Language": "kMDItemLanguages",
        "System.FileVersion": "kMDItemVersion"
    ]

    // macOS: Windows.Storage property retrieval -> URL resource values and Spotlight, with ImageIO and AVFoundation
    // read directly because Spotlight leaves unindexed volumes and folders (external disks, /tmp) without metadata.
    @concurrent
    nonisolated static func retrieveAndInitializePropertiesAsync(_ path: String, forPreviewPane: Bool = true) async -> [FileProperty] {
        let url = URL(fileURLWithPath: path)
        var values: [String: any Sendable] = ["System.ParsingPath": path]
        let resources = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .localizedTypeDescriptionKey, .fileSizeKey])
        values["System.DateCreated"] = resources?.creationDate
        values["System.DateModified"] = resources?.contentModificationDate
        values["System.ItemTypeText"] = resources?.localizedTypeDescription
        values["System.Size"] = resources?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        values.merge(spotlightValues(url)) { $1 }
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true { values.merge(imageValues(url)) { $1 } }
        if type?.conforms(to: .audiovisualContent) == true { values.merge(await mediaValues(url)) { $1 } }
        values["System.FileOwner"] = try? FileManager.default.attributesOfItem(atPath: path)[.ownerAccountName] as? String
        // Spotlight leaves unindexed volumes without these, and picks up a new comment only after it reindexes the file.
        if let tags = try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames, !tags.isEmpty { values["Files.Tags"] = tags }
        if let comment = finderComment(path) { values["System.Comment"] = comment }
        return (forPreviewPane ? previewPaneProperties : detailsPageProperties).map { property in
            var property = property
            property.value = property.property.flatMap { values[$0] }
            return property
        }
    }

    private static func spotlightValues(_ url: URL) -> [String: any Sendable] {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return [:] }
        var values: [String: any Sendable] = [:]
        for (property, attribute) in spotlightAttributes {
            values[property] = MDItemCopyAttribute(item, attribute as CFString).flatMap(sendableValue)
        }
        // Spotlight fills title and headline with the file name for archives and plain text; Windows leaves them empty.
        for property in ["System.Title", "System.Subject"] where values[property] as? String == url.lastPathComponent {
            values[property] = nil
        }
        if let width = MDItemCopyAttribute(item, kMDItemPixelWidth) as? Int, let height = MDItemCopyAttribute(item, kMDItemPixelHeight) as? Int {
            values["System.Image.Dimensions"] = "\(width) x \(height)"
        }
        return values
    }

    private static func sendableValue(_ raw: CFTypeRef) -> (any Sendable)? {
        switch raw {
        case let string as String: string
        case let number as NSNumber: number.doubleValue
        case let date as Date: date
        case let strings as [String]: strings.isEmpty ? nil : strings
        default: nil
        }
    }

    private static func imageValues(_ url: URL) -> [String: any Sendable] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [:] }
        let exif = image[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = image[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = image[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        func number(_ dictionary: [CFString: Any], _ key: CFString) -> Double? { (dictionary[key] as? NSNumber)?.doubleValue }
        var values: [String: any Sendable] = [:]
        if let width = image[kCGImagePropertyPixelWidth] as? Int, let height = image[kCGImagePropertyPixelHeight] as? Int {
            values["System.Image.Dimensions"] = "\(width) x \(height)"
        }
        values["System.Image.BitDepth"] = number(image, kCGImagePropertyDepth)
        values["System.Image.HorizontalResolution"] = number(image, kCGImagePropertyDPIWidth)
        values["System.Image.VerticalResolution"] = number(image, kCGImagePropertyDPIHeight)
        values["System.Image.ColorSpace"] = image[kCGImagePropertyColorModel] as? String
        values["System.Photo.CameraManufacturer"] = tiff[kCGImagePropertyTIFFMake] as? String
        values["System.Photo.CameraModel"] = tiff[kCGImagePropertyTIFFModel] as? String
        values["System.Photo.ExposureTime"] = number(exif, kCGImagePropertyExifExposureTime)
        values["System.Photo.FocalLength"] = number(exif, kCGImagePropertyExifFocalLength)
        values["System.Photo.FNumber"] = number(exif, kCGImagePropertyExifFNumber)
        values["System.Photo.ISOSpeed"] = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.doubleValue
        if let taken = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            values["System.Photo.DateTaken"] = formatter.date(from: taken)
        }
        if let latitude = number(gps, kCGImagePropertyGPSLatitude), let longitude = number(gps, kCGImagePropertyGPSLongitude) {
            values["System.GPS.LatitudeDecimal"] = gps[kCGImagePropertyGPSLatitudeRef] as? String == "S" ? -latitude : latitude
            values["System.GPS.LongitudeDecimal"] = gps[kCGImagePropertyGPSLongitudeRef] as? String == "W" ? -longitude : longitude
        }
        values["System.GPS.Altitude"] = number(gps, kCGImagePropertyGPSAltitude)
        return values
    }

    private static func mediaValues(_ url: URL) async -> [String: any Sendable] {
        let asset = AVURLAsset(url: url)
        var values: [String: any Sendable] = [:]
        if let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds > 0 {
            values["System.Media.Duration"] = duration.seconds
        }
        if let video = try? await asset.loadTracks(withMediaType: .video).first {
            if let size = try? await video.load(.naturalSize), size != .zero {
                values["System.Video.FrameWidth"] = Double(abs(size.width))
                values["System.Video.FrameHeight"] = Double(abs(size.height))
            }
            if let rate = try? await video.load(.nominalFrameRate), rate > 0 { values["System.Video.FrameRate"] = Double(rate) }
            if let bitrate = try? await video.load(.estimatedDataRate), bitrate > 0 { values["System.Video.EncodingBitrate"] = Double(bitrate) }
        }
        if let audio = try? await asset.loadTracks(withMediaType: .audio).first,
           let bitrate = try? await audio.load(.estimatedDataRate), bitrate > 0 {
            values["System.Audio.EncodingBitrate"] = Double(bitrate)
        }
        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        let identifiers: [(String, AVMetadataIdentifier)] = [
            ("System.Title", .commonIdentifierTitle), ("System.Music.Artist", .commonIdentifierArtist),
            ("System.Music.AlbumTitle", .commonIdentifierAlbumName), ("System.Media.Publisher", .commonIdentifierPublisher)
        ]
        for (property, identifier) in identifiers {
            if let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).first,
               let string = try? await item.load(.stringValue) {
                values[property] = string
            }
        }
        return values
    }

    private static func finderComment(_ path: String) -> String? {
        let name = "com.apple.metadata:kMDItemFinderComment"
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        guard data.withUnsafeMutableBytes({ getxattr(path, name, $0.baseAddress, size, 0, 0) }) == size else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? String
    }

    // macOS: IStorageItemExtraProperties.SavePropertiesAsync -> the Finder comment extended attribute, which Spotlight
    // indexes as kMDItemFinderComment; no other Spotlight attribute can be written.
    static func save(_ properties: [FileProperty], to paths: [String]) throws {
        for property in properties where property.modified && property.property == "System.Comment" {
            let comment = property.value as? String ?? ""
            for path in paths {
                if comment.isEmpty {
                    removexattr(path, "com.apple.metadata:kMDItemFinderComment", 0)
                    continue
                }
                let data = try PropertyListSerialization.data(fromPropertyList: comment, format: .binary, options: 0)
                let result = data.withUnsafeBytes {
                    setxattr(path, "com.apple.metadata:kMDItemFinderComment", $0.baseAddress, data.count, 0, 0)
                }
                if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM) }
            }
        }
    }
}
