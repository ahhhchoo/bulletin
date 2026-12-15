#if DEBUG
import UIKit

/// The made-up year and friends behind the "Demo mode" switch. Debug builds only, and nothing here is ever saved to the
/// server. The photos come from the `demopics` folder at the top of the repo (not in git): a build step in project.yml
/// shrinks them into the app as `demo-<name>.jpg`. Without that folder the posts show without their pictures.
enum DemoContent {
    private static var cache: [String: PostImage] = [:]

    private static func picture(_ name: String) -> PostImage? {
        if let hit = cache[name] { return hit }
        guard let url = Bundle.main.url(forResource: "demo-\(name)", withExtension: "jpg"),
              let data = try? Data(contentsOf: url),
              let image = PhotoCropView.upright(data, maxSide: 1200) else { return nil }
        let made = PostImage(uiImage: image)
        cache[name] = made
        return made
    }

    private static func photo(_ name: String, _ caption: String, _ tilt: Double, prompt: Bool = false) -> Post {
        Post(kind: .photo(caption: caption), rotation: tilt, isPromptAnswer: prompt, image: picture(name))
    }
    private static func note(_ text: String, _ tilt: Double, _ color: Int = 0, prompt: Bool = false) -> Post {
        var p = Post(kind: .sticky(text: text), rotation: tilt, isPromptAnswer: prompt)
        p.stickyColor = StickyColor.allCases[color % StickyColor.allCases.count]
        return p
    }
    private static func essay(_ title: String, _ body: String, _ tilt: Double) -> Post {
        Post(kind: .journal(title: title, body: body), rotation: tilt)
    }

    // MARK: my year

    private static func month(_ number: Int, _ short: String, _ full: String, _ title: String, cover: String,
                              notes: Int, _ days: [(Int, [Post])]) -> ShelfMonth {
        var m = ShelfMonth(short: short, year: "26", title: title, photo: -1, full: full)
        m.days = days.map { day, posts in
            var posts = posts
            for i in posts.indices {
                let when = DateComponents(year: 2026, month: number, day: day, hour: 11 + i * 3, minute: (day * 7 + i * 11) % 60)
                posts[i].postedAt = Calendar.current.date(from: when) ?? posts[i].postedAt
            }
            return BoardDay(id: day, posts: posts)
        }
        m.cover = picture(cover)
        m.pins = days.reduce(0) { $0 + $1.1.count }
        m.notes = notes
        m.busiest = days.max { $0.1.count < $1.1.count }?.0 ?? 0
        m.isDemo = true
        return m
    }

    /// Newest first, March to October 2026.
    static var months: [ShelfMonth] {
        [
            month(10, "Oct", "October", "dressing up", cover: "IMG_5986", notes: 19, [
                (24, [note("costume status: one cape, zero plan", -1.6, 1, prompt: true)]),
                (31, [photo("IMG_5986", "she would not let go", 2.1), photo("IMG_5987", "calm for one second", -2.3),
                      photo("IMG_6347", "deep in thought at 1am", 1.4), note("my feet have resigned", -1.2, 2)]),
            ]),
            month(9, "Sep", "September", "dinner at home", cover: "IMG_6437", notes: 7, [
                (6, [photo("IMG_6437", "salmon over rice, again", -1.8), note("learned that rice can be good if you pay attention", 1.5, 3, prompt: true)]),
                (19, [essay("on cooking for one", "I used to think dinner for one didn't count. Cereal over the sink, crackers in bed. This month I tried setting the table anyway: a real bowl, the wooden spoon, rice that I actually waited for.\n\nIt is a small thing and it changed the whole evening. Nobody saw it. That might be why I liked it so much.", 1.7)]),
            ]),
            month(8, "Aug", "August", "extra innings", cover: "IMG_3867", notes: 11, [
                (8, [photo("IMG_3867", "worth every seat in the nosebleeds", 1.9, prompt: true), note("I know two rules of baseball and I cheered for both", -1.4)]),
                (22, [note("fog rolled in. wore every layer I own", 1.2, 2)]),
            ]),
            month(7, "Jul", "July", "too much sun", cover: "IMG_6131", notes: 14, [
                (4, [photo("IMG_6131", "reporting live from the towel", -2.0, prompt: true), note("sunscreen: applied once. regret: ongoing", 1.8, 1)]),
                (18, [note("read forty pages and napped through thirty", -1.5, 3)]),
            ]),
            month(6, "Jun", "June", "tall trees", cover: "IMG_5371", notes: 9, [
                (13, [photo("IMG_5371", "everyone looking up", 1.6, prompt: true), essay("the quiet part", "We drove up with a playlist and a lot to say, and then the trees did something to the volume. Nobody decided to whisper. It just happened.\n\nI stood there with my neck tipped back feeling very small, which turned out to be a relief. Whatever I was worried about on Friday did not make it into the forest.", -1.9)]),
            ]),
            month(5, "May", "May", "long lunches", cover: "IMG_5366", notes: 8, [
                (3, [photo("IMG_5366", "french onion in the sun", -1.7), note("a two hour lunch is a hobby", 1.4, prompt: true)]),
                (17, [note("said yes to coffee after. and then a walk", -2.1, 2)]),
            ]),
            month(4, "Apr", "April", "a very good dog", cover: "DSCF2692", notes: 16, [
                (11, [photo("DSCF2692", "he runs this vineyard", 2.0, prompt: true), note("did not meet the owner. met the manager", -1.3, 3)]),
                (25, [note("still thinking about him", 1.6, 1)]),
            ]),
            month(3, "Mar", "March", "market mornings", cover: "IMG_6288", notes: 6, [
                (7, [photo("IMG_6288", "colors before coffee", -1.5), note("bought three onions. admired forty", 1.7)]),
                (21, [note("the pepper guy remembers me now", -1.8, 2, prompt: true)]),
            ]),
        ]
    }

    // MARK: my answers, for the prompt wall

    private static let questions = [
        "2026-10": "Who did you dress up as?", "2026-09": "What did you learn lately?",
        "2026-08": "What did you do just for fun?", "2026-07": "What’s your favorite spot right now?",
        "2026-06": "What surprised you?", "2026-05": "What made you smile?",
        "2026-04": "Who did you meet?", "2026-03": "What’s the smallest good thing that happened?",
    ]

    static var memories: [PromptMemory] {
        months.enumerated().compactMap { i, month in
            let key = String(format: "2026-%02d", 10 - i)
            guard let question = questions[key], let answer = month.days.flatMap(\.posts).first(where: \.isPromptAnswer) else { return nil }
            return PromptMemory(id: key, question: question, answer: answer)
        }
    }

    // MARK: friends

    struct Person {
        let name: String, into: String, hasNew: Bool, answer: PromptAnswer
        /// Oldest first; the last one is what their block on the Friends tab shows.
        let posts: [Post]
    }

    static var people: [Person] {
        [
            Person(name: "Maya", into: "being a dog bed", hasNew: true, answer: .text("a nap with zero alarms"), posts: [
                note("a nap with zero alarms", 1.8, 0, prompt: true),
                photo("IMG_7847", "I can't get up. look at him", -2.2),
            ]),
            Person(name: "Liam", into: "board games", hasNew: true, answer: .photo(caption: "found it"), posts: [
                note("game night friday. bring snacks and humility", -1.4, 2),
                photo("IMG_7675", "found it", 2.0, prompt: true),
            ]),
            Person(name: "Olivia", into: "golden hour", hasNew: true, answer: .photo(caption: "my people"), posts: [
                note("park again tomorrow?", 1.5, 1),
                photo("IMG_6619", "my people", -1.9, prompt: true),
            ]),
            Person(name: "Emma", into: "finding the best burger", hasNew: true, answer: .text("chili fries, shared"), posts: [
                note("chili fries, shared", -1.6, 3, prompt: true),
                photo("IMG_5142", "burger number six. a contender", 1.7),
            ]),
            Person(name: "Noah", into: "long walks", hasNew: false, answer: .existing, posts: [
                photo("IMG_7595", "this tree has seen things", -1.8, prompt: true),
            ]),
            Person(name: "Ava", into: "heirloom tomatoes", hasNew: false, answer: .text("a tomato with salt"), posts: [
                note("a tomato with salt", 1.3, 2, prompt: true),
                photo("IMG_6286", "I need a bigger bag", -2.0),
            ]),
            Person(name: "Ethan", into: "movie nights", hasNew: false, answer: .existing, posts: [
                photo("IMG_4201", "nobody breathe, it's the ending", 2.1, prompt: true),
            ]),
        ]
    }
}
#endif
