import AppIntents

/// PebbleOS's timeline icons, by their TimelineResourceId.
enum PebbleIcon: String, AppEnum {
    case generic, reminder, flag, message, email, incomingCall
    case missedCall, calendar, scheduled, alarm, birthday, location
    case warning, confirmation, question, failed, thumbsUp, heart
    case arrowUp, arrowDown, activity, running, goal, sleep
    case calories, glucose, weather, sun, partlyCloudy, cloudy
    case lightRain, heavyRain, lightSnow, heavySnow, sunrise, sunset
    case tide, dinner, hotel, flight, car, movie
    case tv, music, radio, cassette, news, stocks
    case bill, sports, football, baseball, basketball, soccer
    case hockey, cricket, settings, noInternet, homeAssistant, unifiProtect
    case tapo, slack, discord, teams, zoom, whatsApp
    case signal, telegram, messenger, faceTime, gmail, outlook
    case googleMaps, photos, instagram, facebook, twitter, bluesky
    case threads, reddit, snapchat, linkedIn, youTube, twitch
    case steam, duolingo, amazon, ebay

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pebble Icon"
    static let caseDisplayRepresentations: [PebbleIcon: DisplayRepresentation] = [
        .generic: "Notification",
        .reminder: "Reminder",
        .flag: "Flag",
        .message: "Message",
        .email: "Email",
        .incomingCall: "Incoming Call",
        .missedCall: "Missed Call",
        .calendar: "Calendar",
        .scheduled: "Scheduled Event",
        .alarm: "Alarm Clock",
        .birthday: "Birthday",
        .location: "Location",
        .warning: "Warning",
        .confirmation: "Confirmation",
        .question: "Question",
        .failed: "Failed",
        .thumbsUp: "Thumbs Up",
        .heart: "Heart",
        .arrowUp: "Arrow Up",
        .arrowDown: "Arrow Down",
        .activity: "Activity",
        .running: "Running",
        .goal: "Fitness Goal",
        .sleep: "Sleep",
        .calories: "Calories",
        .glucose: "Glucose",
        .weather: "Weather",
        .sun: "Sun",
        .partlyCloudy: "Partly Cloudy",
        .cloudy: "Cloudy",
        .lightRain: "Light Rain",
        .heavyRain: "Heavy Rain",
        .lightSnow: "Light Snow",
        .heavySnow: "Heavy Snow",
        .sunrise: "Sunrise",
        .sunset: "Sunset",
        .tide: "Tide",
        .dinner: "Dinner",
        .hotel: "Hotel",
        .flight: "Flight",
        .car: "Car",
        .movie: "Movie",
        .tv: "TV",
        .music: "Music",
        .radio: "Radio",
        .cassette: "Cassette",
        .news: "News",
        .stocks: "Stocks",
        .bill: "Bill",
        .sports: "Sports",
        .football: "American Football",
        .baseball: "Baseball",
        .basketball: "Basketball",
        .soccer: "Soccer",
        .hockey: "Hockey",
        .cricket: "Cricket",
        .settings: "Settings",
        .noInternet: "No Internet",
        .homeAssistant: "Home Assistant",
        .unifiProtect: "UniFi Protect",
        .tapo: "Tapo",
        .slack: "Slack",
        .discord: "Discord",
        .teams: "Teams",
        .zoom: "Zoom",
        .whatsApp: "WhatsApp",
        .signal: "Signal",
        .telegram: "Telegram",
        .messenger: "Messenger",
        .faceTime: "FaceTime",
        .gmail: "Gmail",
        .outlook: "Outlook",
        .googleMaps: "Google Maps",
        .photos: "Photos",
        .instagram: "Instagram",
        .facebook: "Facebook",
        .twitter: "Twitter",
        .bluesky: "Bluesky",
        .threads: "Threads",
        .reddit: "Reddit",
        .snapchat: "Snapchat",
        .linkedIn: "LinkedIn",
        .youTube: "YouTube",
        .twitch: "Twitch",
        .steam: "Steam",
        .duolingo: "Duolingo",
        .amazon: "Amazon",
        .ebay: "eBay",
    ]

    var resource: UInt32 {
        switch self {
        case .generic: return 0x8000_0001
        case .reminder: return 0x8000_0003
        case .flag: return 0x8000_0004
        case .message: return 0x8000_002D
        case .email: return 0x8000_0013
        case .incomingCall: return 0x8000_004E
        case .missedCall: return 0x8000_0002
        case .calendar: return 0x8000_0015
        case .scheduled: return 0x8000_0028
        case .alarm: return 0x8000_000D
        case .birthday: return 0x8000_0017
        case .location: return 0x8000_0052
        case .warning: return 0x8000_001C
        case .confirmation: return 0x8000_0037
        case .question: return 0x8000_003F
        case .failed: return 0x8000_003E
        case .thumbsUp: return 0x8000_0061
        case .heart: return 0x8000_0076
        case .arrowUp: return 0x8000_0062
        case .arrowDown: return 0x8000_0063
        case .activity: return 0x8000_0064
        case .running: return 0x8000_006D
        case .goal: return 0x8000_0042
        case .sleep: return 0x8000_0065
        case .calories: return 0x8000_0069
        case .glucose: return 0x8000_001D
        case .weather: return 0x8000_000E
        case .sun: return 0x8000_0010
        case .partlyCloudy: return 0x8000_0025
        case .cloudy: return 0x8000_0019
        case .lightRain: return 0x8000_0020
        case .heavyRain: return 0x8000_0034
        case .lightSnow: return 0x8000_0021
        case .heavySnow: return 0x8000_0035
        case .sunrise: return 0x8000_0054
        case .sunset: return 0x8000_0055
        case .tide: return 0x8000_0032
        case .dinner: return 0x8000_001B
        case .hotel: return 0x8000_001F
        case .flight: return 0x8000_0036
        case .car: return 0x8000_0018
        case .movie: return 0x8000_0022
        case .tv: return 0x8000_0049
        case .music: return 0x8000_0023
        case .radio: return 0x8000_0027
        case .cassette: return 0x8000_000C
        case .news: return 0x8000_0024
        case .stocks: return 0x8000_002A
        case .bill: return 0x8000_0026
        case .sports: return 0x8000_0011
        case .football: return 0x8000_0014
        case .baseball: return 0x8000_0016
        case .basketball: return 0x8000_004A
        case .soccer: return 0x8000_0029
        case .hockey: return 0x8000_001E
        case .cricket: return 0x8000_001A
        case .settings: return 0x8000_0053
        case .noInternet: return 0x8000_002C
        case .homeAssistant: return 0x8000_007F
        case .unifiProtect: return 0x8000_0083
        case .tapo: return 0x8000_008C
        case .slack: return 0x8000_0074
        case .discord: return 0x8000_0079
        case .teams: return 0x8000_0081
        case .zoom: return 0x8000_0084
        case .whatsApp: return 0x8000_0005
        case .signal: return 0x8000_0087
        case .telegram: return 0x8000_0007
        case .messenger: return 0x8000_000A
        case .faceTime: return 0x8000_006E
        case .gmail: return 0x8000_0009
        case .outlook: return 0x8000_0040
        case .googleMaps: return 0x8000_0070
        case .photos: return 0x8000_0072
        case .instagram: return 0x8000_003B
        case .facebook: return 0x8000_000B
        case .twitter: return 0x8000_0006
        case .bluesky: return 0x8000_007A
        case .threads: return 0x8000_0082
        case .reddit: return 0x8000_008A
        case .snapchat: return 0x8000_0045
        case .linkedIn: return 0x8000_0073
        case .youTube: return 0x8000_0086
        case .twitch: return 0x8000_0088
        case .steam: return 0x8000_0080
        case .duolingo: return 0x8000_007B
        case .amazon: return 0x8000_006F
        case .ebay: return 0x8000_0085
        }
    }
}

/// Colors of the Pebble's screen, by Pebble's own names for them, as GColor8.
enum PebbleColor: String, AppEnum {
    case oxfordBlue, cobaltBlue, blueMoon, vividCerulean, tiffanyBlue, islamicGreen
    case jaegerGreen, mayGreen, yellow, chromeYellow, orange, sunsetOrange
    case windsorTan, red, folly, shockingPink, fashionMagenta, vividViolet
    case indigo, lightGray, darkGray, black

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pebble Color"
    static let caseDisplayRepresentations: [PebbleColor: DisplayRepresentation] = [
        .oxfordBlue: "Oxford Blue",
        .cobaltBlue: "Cobalt Blue",
        .blueMoon: "Blue Moon",
        .vividCerulean: "Vivid Cerulean",
        .tiffanyBlue: "Tiffany Blue",
        .islamicGreen: "Islamic Green",
        .jaegerGreen: "Jaeger Green",
        .mayGreen: "May Green",
        .yellow: "Yellow",
        .chromeYellow: "Chrome Yellow",
        .orange: "Orange",
        .sunsetOrange: "Sunset Orange",
        .windsorTan: "Windsor Tan",
        .red: "Red",
        .folly: "Folly",
        .shockingPink: "Shocking Pink",
        .fashionMagenta: "Fashion Magenta",
        .vividViolet: "Vivid Violet",
        .indigo: "Indigo",
        .lightGray: "Light Gray",
        .darkGray: "Dark Gray",
        .black: "Black",
    ]

    var argb: UInt8 {
        switch self {
        case .oxfordBlue: return 0b11000001
        case .cobaltBlue: return 0b11000110
        case .blueMoon: return 0b11000111
        case .vividCerulean: return 0b11001011
        case .tiffanyBlue: return 0b11001010
        case .islamicGreen: return 0b11001000
        case .jaegerGreen: return 0b11001001
        case .mayGreen: return 0b11011001
        case .yellow: return 0b11111100
        case .chromeYellow: return 0b11111000
        case .orange: return 0b11110100
        case .sunsetOrange: return 0b11110101
        case .windsorTan: return 0b11100100
        case .red: return 0b11110000
        case .folly: return 0b11110001
        case .shockingPink: return 0b11110111
        case .fashionMagenta: return 0b11110010
        case .vividViolet: return 0b11100011
        case .indigo: return 0b11010010
        case .lightGray: return 0b11101010
        case .darkGray: return 0b11010101
        case .black: return 0b11000000
        }
    }
}

/// Vibration patterns: milliseconds on and off by turns.
enum PebbleVibration: String, AppEnum {
    case short, long, double, triple, heartbeat, sos

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pebble Vibration"
    static let caseDisplayRepresentations: [PebbleVibration: DisplayRepresentation] = [
        .short: "Short",
        .long: "Long",
        .double: "Double",
        .triple: "Triple",
        .heartbeat: "Heartbeat",
        .sos: "SOS",
    ]

    var durations: [Int] {
        switch self {
        case .short: return [250]
        case .long: return [500]
        case .double: return [100, 100, 100]
        case .triple: return [100, 100, 100, 100, 100]
        case .heartbeat: return [80, 120, 160, 600, 80, 120, 160]
        case .sos: return [100, 100, 100, 100, 100, 300, 300, 100, 300, 100, 300, 300, 100, 100, 100, 100, 100]
        }
    }
}
