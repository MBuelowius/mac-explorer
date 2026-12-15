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

    // macOS: Windows property system keys -> Spotlight attributes.
    private static let spotlightAttributes: [String: String] = [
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
    nonisolated static func retrieveAndInitializePropertiesAsync(_ path: String) async -> [FileProperty] {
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
        return previewPaneProperties.map { property in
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
}
