import Foundation

// The demo realm's people, channels and conversations: Skylark Weather, an
// invented co-op of volunteers who run backyard weather stations. Nobody
// and nothing here comes from a real Zulip organization. Times are given
// as days before the demo's "now" and a wall-clock time on that day, so
// the transcripts read the same whatever "now" a screenshot run picks.

struct DemoPerson: Sendable {
    var id: Int
    var name: String
    var email: String
    var isBot = false
}

struct DemoChannel: Sendable {
    var id: Int
    var name: String
    var description: String
    var color: String
    var folder: Int?
    /// Subscribed channels are in the sidebar; the rest only in All Channels.
    var subscribed = true
    var archived = false
    var weeklyTraffic = 0
}

struct DemoReaction: Sendable {
    var name: String
    var code: String
    var users: [Int]
}

struct DemoMessage: Sendable {
    enum Recipient: Sendable {
        case channel(Int, topic: String)
        /// Every participant but the sender.
        case dm([Int])
    }

    var recipient: Recipient
    var sender: Int
    var daysAgo: Int
    var time: String
    var html: String
    var reactions: [DemoReaction] = []
    var starred = false
}

enum DemoContent {
    static let realmName = "Skylark Weather"
    static let selfUserId = 1

    static let people: [DemoPerson] = [
        DemoPerson(id: 1, name: "Robin Ash", email: "robin@skylark.example"),
        DemoPerson(id: 2, name: "Maren Holt", email: "maren@skylark.example"),
        DemoPerson(id: 3, name: "Tomás Ibarra", email: "tomas@skylark.example"),
        DemoPerson(id: 4, name: "Keiko Arai", email: "keiko@skylark.example"),
        DemoPerson(id: 5, name: "Samuel Okafor", email: "samuel@skylark.example"),
        DemoPerson(id: 6, name: "Lena Fischer", email: "lena@skylark.example"),
        DemoPerson(id: 7, name: "Priya Raman", email: "priya@skylark.example"),
        DemoPerson(id: 8, name: "Jonah Whitfield", email: "jonah@skylark.example"),
        DemoPerson(id: 9, name: "Grace Windsor", email: "grace@skylark.example"),
        DemoPerson(id: 10, name: "Inès Moreau", email: "ines@skylark.example"),
        DemoPerson(id: 11, name: "Dmitri Sokolov", email: "dmitri@skylark.example"),
        DemoPerson(id: 12, name: "Hana Kim", email: "hana@skylark.example"),
        DemoPerson(id: 13, name: "Wren Calloway", email: "wren@skylark.example"),
        DemoPerson(id: 14, name: "Station Bot", email: "station-bot@skylark.example", isBot: true),
    ]

    static let folders: [(id: Int, name: String)] = [
        (1, "Community"),
        (2, "Projects"),
        (3, "Help & feedback"),
    ]

    static let channels: [DemoChannel] = [
        DemoChannel(id: 10, name: "announce", description: "Network news and release notes.", color: "#76ce90", folder: 1, weeklyTraffic: 3),
        DemoChannel(id: 11, name: "general", description: "Say hello. Everything that fits nowhere else.", color: "#f5ce6e", folder: 1, weeklyTraffic: 40),
        DemoChannel(id: 12, name: "field reports", description: "Notes and readings from your station.", color: "#94c849", folder: 1, weeklyTraffic: 55),
        DemoChannel(id: 13, name: "off topic", description: "Kites, clouds and other distractions.", color: "#c8bebf", folder: 1, weeklyTraffic: 20),
        DemoChannel(id: 20, name: "firmware", description: "Station firmware: sensors, power and radio.", color: "#a6c7e5", folder: 2, weeklyTraffic: 80),
        DemoChannel(id: 21, name: "hardware", description: "Enclosures, masts, wiring and sensors.", color: "#e79ab5", folder: 2, weeklyTraffic: 60),
        DemoChannel(id: 22, name: "forecasting", description: "Models, nowcasts and verification.", color: "#bfd56f", folder: 2, weeklyTraffic: 35),
        DemoChannel(id: 23, name: "maps & data", description: "The public station map and the data archive.", color: "#53a063", folder: 2, weeklyTraffic: 25),
        DemoChannel(id: 24, name: "design", description: "The Skylark app and website.", color: "#b0a5fd", folder: 2, weeklyTraffic: 15),
        DemoChannel(id: 30, name: "help", description: "Ask anything about running a station.", color: "#addfe5", folder: 3, weeklyTraffic: 45),
        DemoChannel(id: 31, name: "feedback", description: "Ideas and bug reports for the app and the map.", color: "#f4ae55", folder: 3, weeklyTraffic: 30),
        // Not subscribed: listed in All Channels.
        DemoChannel(id: 40, name: "air quality", description: "Particulate sensors and what they tell us.", color: "#a6dcbf", folder: 2, subscribed: false),
        DemoChannel(id: 41, name: "events", description: "Meetups, workshops and school visits.", color: "#ee7e4a", folder: 1, subscribed: false),
        DemoChannel(id: 42, name: "historical data", description: "Digitizing old logbooks and climate records.", color: "#9987e1", folder: 2, subscribed: false),
        DemoChannel(id: 43, name: "lightning", description: "Lightning detectors and storm tracking.", color: "#e7cc4d", folder: 2, subscribed: false),
        DemoChannel(id: 44, name: "radio links", description: "LoRa gateways for stations beyond Wi-Fi.", color: "#4f8de4", folder: 2, subscribed: false),
        DemoChannel(id: 45, name: "rain gauges", description: "Tipping buckets, siphons and snow.", color: "#95a5fd", folder: 2, subscribed: false),
        DemoChannel(id: 46, name: "school stations", description: "For teachers running a station with a class.", color: "#c2726a", folder: 1, subscribed: false),
        DemoChannel(id: 47, name: "solar power", description: "Panels, batteries and getting through December.", color: "#fae589", folder: 2, subscribed: false),
        DemoChannel(id: 48, name: "translations", description: "Translating the app, the map and the guides.", color: "#bd86e5", folder: 1, subscribed: false),
        DemoChannel(id: 49, name: "wind energy", description: "Small turbines, and whether a station can tell you if one would pay.", color: "#a47462", folder: 2, subscribed: false),
        // Archived.
        DemoChannel(id: 60, name: "wind tunnel tests", description: "Testing anemometer cups at the university, spring 2025.", color: "#c6a8ad", folder: 2, subscribed: false, archived: true),
        DemoChannel(id: 61, name: "winter challenge 2025", description: "Who kept their station online all winter?", color: "#c2c2c2", folder: 1, subscribed: false, archived: true),
    ]

    /// Unread counts per topic, for the sidebar's badges. They count
    /// messages newer than any the demo serves (see DemoServer), so every
    /// message shown is already read and nothing opens at a NEW marker.
    static let unreadTopics: [(channel: Int, topic: String, count: Int)] = [
        (11, "Welcome, new station hosts!", 3),
        (12, "First frost", 6),
        (13, "Cloud of the week", 9),
        (20, "Battery reports every 10 minutes", 8),
        (20, "Rain gauge debounce", 4),
        (22, "Fog nowcast for the river", 2),
        (23, "Station alerts", 1),
        (24, "Feels-like reading in the app", 5),
        (30, "Anemometer reads low in light wind", 1),
        (31, "Dark mode for the map", 12),
    ]

    /// The topic the iPhone's Channel shot opens.
    static let featuredTopic = (channel: 21, topic: "Wind vane offset after the storm")

    /// The search the Search shots show.
    static let searchTerm = "wind"

    // MARK: Messages

    private static func emoji(_ name: String, _ code: String) -> String {
        #"<span aria-label="\#(name.replacingOccurrences(of: "_", with: " "))" class="emoji emoji-\#(code)" role="img" title="\#(name.replacingOccurrences(of: "_", with: " "))">:\#(name):</span>"#
    }

    private static func mention(_ id: Int, silent: Bool = false) -> String {
        let name = people.first { $0.id == id }?.name ?? "?"
        return silent
            ? #"<span class="user-mention silent" data-user-id="\#(id)">\#(name)</span>"#
            : #"<span class="user-mention" data-user-id="\#(id)">@\#(name)</span>"#
    }

    private static let thumbsUp = ("+1", "1f44d")
    private static let heart = ("heart", "2764")
    private static let tada = ("tada", "1f389")
    private static let laughing = ("laughing", "1f606")

    private static func r(_ emoji: (String, String), _ users: [Int]) -> DemoReaction {
        DemoReaction(name: emoji.0, code: emoji.1, users: users)
    }

    private static func ch(_ id: Int, _ topic: String) -> DemoMessage.Recipient {
        .channel(id, topic: topic)
    }

    static let messages: [DemoMessage] = [
        // #announce
        DemoMessage(
            recipient: ch(10, "Winter meetup: December 12"), sender: 2, daysAgo: 3, time: "11:00",
            html: "<p>Our winter meetup is on <strong>Saturday, December 12</strong> at the Harbor Library, 10:00–14:00. Bring a station you'd like help with: there will be spare sensors and a soldering bench.</p>",
            reactions: [r(thumbsUp, [3, 5, 8, 10, 12]), r(tada, [7])]),
        DemoMessage(
            recipient: ch(10, "Firmware 3.2 is out"), sender: 2, daysAgo: 0, time: "08:05",
            html: "<p><strong>Skylark firmware 3.2</strong> is out for every station. Highlights:</p><ul><li>Gusts are measured over a 3-second average</li><li>The rain gauge no longer counts phantom tips on a windy day</li><li>Battery reports every 10 minutes instead of hourly</li></ul><p>Stations update themselves overnight. Thanks to \(mention(3)) and everyone who tested the betas! \(emoji("tada", "1f389"))</p>",
            reactions: [r(tada, [3, 4, 5, 6, 8, 9]), r(heart, [7, 10])],
            starred: true),

        // #general
        DemoMessage(
            recipient: ch(11, "Welcome, new station hosts!"), sender: 2, daysAgo: 1, time: "09:12",
            html: "<p>A warm welcome to the eleven hosts who joined this month \(emoji("wave", "1f44b")) Say hello here, and tell us where your station sits: rooftop, garden or school yard?</p>"),
        DemoMessage(
            recipient: ch(11, "Welcome, new station hosts!"), sender: 10, daysAgo: 1, time: "09:40",
            html: "<p>Hello from the coast! Mine is on a pole in our vegetable garden, about 3 m up. The gulls have already inspected it.</p>",
            reactions: [r(laughing, [2, 8, 12])]),
        DemoMessage(
            recipient: ch(11, "Welcome, new station hosts!"), sender: 11, daysAgo: 1, time: "10:15",
            html: "<p>Rooftop, in the old town. It looks straight down the river, which makes for some interesting fog readings.</p>"),
        DemoMessage(
            recipient: ch(11, "Welcome, new station hosts!"), sender: 12, daysAgo: 0, time: "07:52",
            html: "<p>School yard! Our year 6 class checks the readings every morning and compares them with the forecast. They are <em>very</em> strict judges.</p>",
            reactions: [r(heart, [2, 4, 7]), r(laughing, [11])]),

        // #field reports
        DemoMessage(
            recipient: ch(12, "Windy Saturday on the ridge"), sender: 8, daysAgo: 3, time: "16:20",
            html: "<p>Peak gust of <strong>71 km/h</strong> at 15:48, the highest the ridge station has ever logged. The mast held, the cups kept spinning, and I kept my hat on. Mostly.</p>",
            reactions: [r(("dash", "1f4a8"), [5, 6, 9])]),
        DemoMessage(
            recipient: ch(12, "Windy Saturday on the ridge"), sender: 9, daysAgo: 3, time: "16:45",
            html: "<p>The same front reached the valley 20 minutes later: 54 km/h here, and the pressure fell 6 hPa in two hours.</p>"),
        DemoMessage(
            recipient: ch(12, "Windy Saturday on the ridge"), sender: 4, daysAgo: 3, time: "17:30",
            html: "<p>Nice catch, both of you. The model had the front an hour early; I'll add your timings to the verification sheet.</p>"),
        DemoMessage(
            recipient: ch(12, "First frost"), sender: 10, daysAgo: 0, time: "07:30",
            html: "<p>First frost of the season this morning: −1.4 °C at 06:10, and −3.8 °C on the grass sensor. The garden is sparkling. \(emoji("snowflake", "2744"))</p>",
            reactions: [r(("snowflake", "2744"), [1, 8, 12])]),
        DemoMessage(
            recipient: ch(12, "First frost"), sender: 8, daysAgo: 0, time: "08:12",
            html: "<p>Only 0.6 °C up on the ridge, but the fog is thick enough to slice.</p>"),

        // #off topic
        DemoMessage(
            recipient: ch(13, "Cloud of the week"), sender: 7, daysAgo: 2, time: "18:05",
            html: "<p>Lenticular clouds over the hills tonight, stacked like pancakes. Nominations for cloud of the week are open. \(emoji("cloud", "2601"))</p>",
            reactions: [r(heart, [2, 9, 13])]),

        // #firmware
        DemoMessage(
            recipient: ch(20, "Gust detection"), sender: 3, daysAgo: 2, time: "14:30",
            html: "<p>Gusts now come from a rolling 3-second average of the 4 Hz samples, so a single noisy pulse no longer counts as a gust:</p><div class=\"codehilite\" data-code-language=\"C\"><pre><span></span><code>gust_kmh = max(gust_kmh, mean(samples, 12));\n</code></pre></div>"),
        DemoMessage(
            recipient: ch(20, "Gust detection"), sender: 5, daysAgo: 2, time: "15:02",
            html: "<p>Tested on the bench with a fan: the spikes are gone and real gusts still show. \(emoji("+1", "1f44d"))</p>"),
        DemoMessage(
            recipient: ch(20, "Rain gauge debounce"), sender: 5, daysAgo: 1, time: "13:20",
            html: "<p>Merged the debounce: tips closer than 150 ms apart now count once. On a windy day the old code counted up to 8% too much rain.</p>"),
        DemoMessage(
            recipient: ch(20, "Rain gauge debounce"), sender: 3, daysAgo: 1, time: "13:45",
            html: "<p>Thanks! That explains the suspiciously wet readings from the pier station.</p>",
            reactions: [r(laughing, [5, 10])]),
        DemoMessage(
            recipient: ch(20, "Battery reports every 10 minutes"), sender: 3, daysAgo: 0, time: "08:40",
            html: "<p>With 3.2, battery voltage goes out every 10 minutes. If your solar panel is small, watch <code>batt_mv</code> on the map for a week and tell us if it sags overnight.</p>"),
        DemoMessage(
            recipient: ch(20, "Battery reports every 10 minutes"), sender: 6, daysAgo: 0, time: "09:02",
            html: "<p>The map plots it already: click a station, then <strong>Power</strong>. I'll add an alert below 3,500 mV.</p>",
            reactions: [r(thumbsUp, [3, 12])]),

        // #hardware
        DemoMessage(
            recipient: ch(21, "Radiation shield for the new board"), sender: 5, daysAgo: 4, time: "15:00",
            html: "<p>Printed the new radiation shield in white ASA: nine plates with 2 mm gaps. It keeps the board out of the sun without trapping heat.</p>",
            reactions: [r(heart, [7])]),
        DemoMessage(
            recipient: ch(21, "Radiation shield for the new board"), sender: 7, daysAgo: 4, time: "15:40",
            html: "<p>That's handsome. Can we put the print files on the website?</p>"),
        DemoMessage(
            recipient: ch(21, "Wind vane offset after the storm"), sender: 8, daysAgo: 2, time: "10:05",
            html: "<p>Since Saturday's gusts my wind vane reads about 20° off: north shows as 340°. Did the storm twist the mast, or the vane on its shaft?</p>"),
        DemoMessage(
            recipient: ch(21, "Wind vane offset after the storm"), sender: 5, daysAgo: 2, time: "10:31",
            html: "<p>Probably the vane slipping on its shaft: the set screw works loose with vibration. Line it up with a compass and tighten the screw a quarter turn past snug.</p>"),
        DemoMessage(
            recipient: ch(21, "Wind vane offset after the storm"), sender: 8, daysAgo: 2, time: "10:48",
            html: "<p>Set screw it was. It reads 2° off now.</p>"),
        DemoMessage(
            recipient: ch(21, "Wind vane offset after the storm"), sender: 5, daysAgo: 2, time: "10:52",
            html: "<p>A drop of thread locker keeps it there through the winter.</p>",
            reactions: [r(thumbsUp, [8])]),
        DemoMessage(
            recipient: ch(21, "Wind vane offset after the storm"), sender: 9, daysAgo: 1, time: "18:30",
            html: "<p>Mine drifted too. Can I correct the offset in software instead of climbing the mast in November? \(emoji("sweat_smile", "1f605"))</p>"),
        DemoMessage(
            recipient: ch(21, "Wind vane offset after the storm"), sender: 3, daysAgo: 1, time: "19:02",
            html: "<p>Yes: set <code>vane_offset</code> in the station's settings, in degrees. It's applied before averaging, so gust directions come out right too.</p>",
            reactions: [r(thumbsUp, [9, 5])]),
        DemoMessage(
            recipient: ch(21, "Wind vane offset after the storm"), sender: 9, daysAgo: 0, time: "07:58",
            html: "<p>Set it to 14° and checked it against the airport's wind direction: within 3°, and no ladder. Thanks, \(mention(3, silent: true))!</p>",
            reactions: [r(heart, [3, 5])]),
        DemoMessage(
            recipient: ch(21, "Wind vane offset after the storm"), sender: 1, daysAgo: 0, time: "08:20",
            html: "<p>I've added it to the setup guide: <a href=\"https://skylark.example/guide/vane\">Lining up the wind vane</a>.</p>",
            reactions: [r(thumbsUp, [2, 8, 9])]),
        DemoMessage(
            recipient: ch(21, "Wind vane offset after the storm"), sender: 5, daysAgo: 0, time: "09:15",
            html: "<p>Perfect. I'll link the guide from the hardware FAQ as well.</p>"),

        // #forecasting
        DemoMessage(
            recipient: ch(22, "Wind chill and heat index"), sender: 4, daysAgo: 1, time: "11:05",
            html: "<p>For the app's \"feels like\" reading, I'd use the North American wind chill formula below 10 °C, when the wind is above 4.8 km/h:</p><p><span class=\"katex-display\"><span class=\"katex\"><span class=\"katex-mathml\"><math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\"><semantics><mrow></mrow><annotation encoding=\"application/x-tex\">T_{wc} = 13.12 + 0.6215\\,T - 11.37\\,v^{0.16} + 0.3965\\,T\\,v^{0.16}</annotation></semantics></math></span></span></span></p><p>with <em>T</em> the air temperature in °C and <em>v</em> the wind speed in km/h.</p>",
            starred: true),
        DemoMessage(
            recipient: ch(22, "Wind chill and heat index"), sender: 7, daysAgo: 1, time: "11:30",
            html: "<p>Lovely. And above 27 °C we switch to the heat index?</p>"),
        DemoMessage(
            recipient: ch(22, "Wind chill and heat index"), sender: 4, daysAgo: 1, time: "11:42",
            html: "<p>Yes, and in between we just show the temperature. I'll write it up in <a class=\"stream\" data-stream-id=\"24\" href=\"/#narrow/channel/24-design\">#design</a>.</p>"),
        DemoMessage(
            recipient: ch(22, "Fog nowcast for the river"), sender: 4, daysAgo: 0, time: "09:20",
            html: "<p>The dew point depression at the river stations is under 1 °C and falling. Fog is likely until about 11:00; the nowcast is on the map.</p>",
            reactions: [r(("eyes", "1f440"), [6, 11])]),
        DemoMessage(
            recipient: ch(22, "Fog nowcast for the river"), sender: 11, daysAgo: 0, time: "09:31",
            html: "<p>Confirmed from the rooftop: I can't see the bridge.</p>",
            reactions: [r(laughing, [4, 1])]),

        // #maps & data
        DemoMessage(
            recipient: ch(23, "New map layers"), sender: 6, daysAgo: 2, time: "12:00",
            html: "<p>The public map has two new layers: <strong>pressure</strong> and <strong>rain since midnight</strong>. Hover over a station for its latest reading.</p>",
            reactions: [r(tada, [2, 4, 8])]),
        DemoMessage(
            recipient: ch(23, "New map layers"), sender: 2, daysAgo: 2, time: "12:20",
            html: "<p>Beautiful work, Lena.</p>"),
        DemoMessage(
            recipient: ch(23, "Station alerts"), sender: 14, daysAgo: 0, time: "06:00",
            html: "<p>Station <strong>SKY-042</strong> (Harbor Library) is back online after 3 hours.</p>"),

        // #design
        DemoMessage(
            recipient: ch(24, "Feels-like reading in the app"), sender: 7, daysAgo: 0, time: "08:55",
            html: "<p>First mockups of the \"feels like\" line: it sits under the temperature in a smaller size, and a tap explains the formula. Comments welcome!</p>"),
        DemoMessage(
            recipient: ch(24, "Feels-like reading in the app"), sender: 10, daysAgo: 0, time: "09:10",
            html: "<p>Clear and calm. Could the tap also say which wind speed it used?</p>",
            reactions: [r(thumbsUp, [7, 4])]),

        // #help
        DemoMessage(
            recipient: ch(30, "Anemometer reads low in light wind"), sender: 13, daysAgo: 1, time: "16:10",
            html: "<p>My anemometer shows 0 km/h on days when the trees are clearly moving. Is the bearing worn?</p>"),
        DemoMessage(
            recipient: ch(30, "Anemometer reads low in light wind"), sender: 5, daysAgo: 1, time: "16:35",
            html: "<p>Cup anemometers need about 1–2 km/h to start turning, so very light air reads as calm. If it still reads 0 in a steady breeze, spin it by hand: it should coast for 20 seconds or more.</p>"),
        DemoMessage(
            recipient: ch(30, "Anemometer reads low in light wind"), sender: 13, daysAgo: 1, time: "17:02",
            html: "<p>It stops after 5. A new bearing it is, then. Thanks!</p>"),
        DemoMessage(
            recipient: ch(30, "Station offline after the update"), sender: 12, daysAgo: 0, time: "09:05",
            html: "<p>Our school station has been offline since 02:00. The light blinks green twice, then nothing. Should I just restart it?</p>"),
        DemoMessage(
            recipient: ch(30, "Station offline after the update"), sender: 3, daysAgo: 0, time: "09:24",
            html: "<p>Two green blinks means it's waiting for Wi-Fi. Did the school change its network password over the weekend? Hold the button for 5 seconds to go back to setup.</p>"),
        DemoMessage(
            recipient: ch(30, "Station offline after the update"), sender: 12, daysAgo: 0, time: "09:38",
            html: "<p>They did! Back online. \(emoji("tada", "1f389"))</p>",
            reactions: [r(tada, [3, 2])]),

        // #feedback
        DemoMessage(
            recipient: ch(31, "Dark mode for the map"), sender: 11, daysAgo: 2, time: "20:10",
            html: "<p>Could the map follow the system's dark mode? At night it lights up the whole room.</p>"),
        DemoMessage(
            recipient: ch(31, "Dark mode for the map"), sender: 6, daysAgo: 1, time: "08:30",
            html: "<p>Yes, it's planned for the next release.</p>",
            reactions: [r(thumbsUp, [11, 7])]),

        // Direct messages
        DemoMessage(
            recipient: .dm([1]), sender: 2, daysAgo: 1, time: "17:15",
            html: "<p>Could you read over the setup guide before the meetup? No rush.</p>"),
        DemoMessage(
            recipient: .dm([2]), sender: 1, daysAgo: 1, time: "17:40",
            html: "<p>Happy to. I'll go through it this week.</p>"),
        DemoMessage(
            recipient: .dm([1, 3]), sender: 4, daysAgo: 0, time: "08:30",
            html: "<p>Shall we meet on Thursday to plan the forecast verification work?</p>"),
    ]
}
