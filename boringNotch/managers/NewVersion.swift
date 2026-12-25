//
//  NewVersion.swift
//  boringNotch
//
//  Looks for a newer release on GitHub once a day, for builds without an update feed of their own.
//  It only asks which release is the latest; downloading it stays with the user.
//

import Defaults
import SwiftUI

extension Defaults.Keys {
    static let looksForNewVersions = Key<Bool>("looksForNewVersions", default: true)
    /// The last version the notch has told the user about, so it says so only once.
    static let announcedVersion = Key<String>("announcedVersion", default: "")
}

@MainActor
final class NewVersion: ObservableObject {
    static let shared = NewVersion()

    /// Where this build's code and releases are, written into it when it was packed.
    static let source = (Bundle.main.object(forInfoDictionaryKey: "NotchSource") as? String).flatMap(URL.init(string:))

    struct Release: Equatable {
        let version: String
        let page: URL
    }

    enum Answer { case none, asking, upToDate, unreachable }

    @Published private(set) var release: Release?
    @Published private(set) var answer = Answer.none

    private init() {}

    func start() {
        guard Self.source != nil else { return }
        Task {
            // Not among everything else that happens when the app opens.
            try? await Task.sleep(for: .seconds(40))
            while true {
                if Defaults[.looksForNewVersions] { await look() }
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
        }
    }

    func look() async {
        guard let source = Self.source, answer != .asking,
              let address = URL(string: "https://api.github.com/repos\(source.path)/releases/latest") else { return }
        answer = .asking
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        struct Latest: Decodable { let tag_name: String, html_url: URL }
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              let latest = try? JSONDecoder().decode(Latest.self, from: data), latest.html_url.host() == "github.com" else { return answer = .unreachable }

        let version = latest.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
        guard let own = Bundle.main.releaseVersionNumber, version.compare(own, options: .numeric) == .orderedDescending else {
            (release, answer) = (nil, .upToDate)
            return
        }
        (release, answer) = (Release(version: version, page: latest.html_url), .none)
        guard Defaults[.announcedVersion] != version else { return }
        Defaults[.announcedVersion] = version
        NotchNews.shared.show(.init(symbol: "arrow.down.circle.fill", tint: .green, title: "Version \(version) is out", text: "get it from the notch's menu"))
    }
}

// MARK: - In the menu and the settings

struct NewVersionButton: View {
    @ObservedObject private var new = NewVersion.shared

    var body: some View {
        if let release = new.release {
            Button("Get Version \(release.version)…") { NSWorkspace.shared.open(release.page) }
        } else {
            Button(new.answer == .asking ? "Looking for Updates…" : "Check for Updates…") { Task { await new.look() } }
                .disabled(new.answer == .asking)
        }
    }
}

struct NewVersionSettings: View {
    @ObservedObject private var new = NewVersion.shared

    var body: some View {
        Section {
            Defaults.Toggle("Look for new versions once a day", key: .looksForNewVersions)
            HStack {
                Text(state).foregroundStyle(.secondary)
                Spacer()
                NewVersionButton()
            }
        } header: {
            Text("Software updates")
        } footer: {
            Text("The notch asks GitHub which release is the latest. You download it yourself.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private var state: String {
        if let release = new.release { return "Version \(release.version) is out" }
        return switch new.answer {
        case .none: "Version \(Bundle.main.releaseVersionNumber ?? "")"
        case .asking: "Asking GitHub"
        case .upToDate: "This is the latest version"
        case .unreachable: "GitHub can't be reached"
        }
    }
}
