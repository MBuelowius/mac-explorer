// Copyright (c) Files Community
// Licensed under the MIT License.

struct AppThemeResourceItem: Equatable {
    var name: String
    var backgroundColor: String
}

@MainActor
enum AppThemeResourceFactory {
    static let appThemeResources: [AppThemeResourceItem] = [
        ("#00000000", "Default"), ("#32FFB900", "YellowGold"), ("#32F7630C", "OrangeBright"), ("#32D13438", "BrickRed"),
        ("#32FF4343", "ModRed"), ("#32EA005E", "Red"), ("#32EA005E", "RoseBright"), ("#320078D7", "Blue"),
        ("#328764B8", "IrisPastel"), ("#32B146C2", "VioletRedLight"), ("#320099BC", "CoolBlueBright"), ("#3200B7C3", "Seafoam"),
        ("#3200B294", "MintLight"), ("#327A7574", "Gray"), ("#32107C10", "Green"), ("#32767676", "Overcast"),
        ("#324C4A48", "Storm"), ("#3269797E", "BlueGray"), ("#324A5459", "GrayDark"), ("#327E735F", "Camouflage")
    ].map { AppThemeResourceItem(name: $0.1.getLocalizedResource(), backgroundColor: $0.0) }
}
