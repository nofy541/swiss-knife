import SwiftUI

private struct BetaContributor: Decodable, Identifiable {
    let name: String
    let url: String?
    let changes: [String]

    var id: String { name }
}

private struct CreditsLinkItem: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
}

private struct CreditsEntry: Identifiable {
    let id = UUID()
    let name: String
    let role: String
    let links: [CreditsLinkItem]

    init(_ name: String, _ role: String, links: [(String, String)] = []) {
        self.name = name
        self.role = role
        self.links = links.compactMap { item in
            guard let url = URL(string: item.1) else { return nil }
            return CreditsLinkItem(title: item.0, url: url)
        }
    }
}

struct CreditsView: View {
    private var betaContributors: [BetaContributor] {
        guard let url = Bundle.main.url(forResource: "BetaContributors", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([BetaContributor].self, from: data) else {
            return []
        }
        return list
    }

    private let exploitCredits: [CreditsEntry] = [
        CreditsEntry(
            "hotd0g",
            "Simon Münch (lostfnm) — sandbox escape и файловый райтер для iOS 15.0–27.3. Лицензия GPL-3.0-or-later.",
            links: [("GitHub · lostfnm/hotd0g", "https://github.com/lostfnm/hotd0g")]
        ),
        CreditsEntry(
            "WorseQuery / pathleak",
            "Taj C (forcequitOS) — worse_query и pathleak: sandbox escape и container resolution для iOS 26.0–27.3. Лицензия GPL-3.0.",
            links: [("GitHub · forcequitOS/worse_query", "https://github.com/forcequitOS/worse_query")]
        ),
        CreditsEntry(
            "SparseRestore / SparseBox / Nugget-Mobile",
            "James Gill (JJTech0130), Duy Tran Khanh (khanhduytran0) и leminlimez — restore-транспорт, SparseBox и backup-формат Nugget-Mobile.",
            links: [
                ("GitHub · JJTech0130/SparseRestore", "https://github.com/JJTech0130/SparseRestore"),
                ("GitHub · khanhduytran0/SparseBox", "https://github.com/khanhduytran0/SparseBox"),
                ("GitHub · leminlimez/Nugget-Mobile", "https://github.com/leminlimez/Nugget-Mobile")
            ]
        ),
        CreditsEntry(
            "PosterRestore / Pocket-Poster",
            "leminlimez и contributors — PosterBoard wallpaper injector и пакеты .tendies. Лицензия GPL-3.0.",
            links: [("GitHub · leminlimez/Pocket-Poster", "https://github.com/leminlimez/Pocket-Poster")]
        ),
        CreditsEntry(
            "MacDirtyCow",
            "Ian Beer (Google Project Zero) — оригинальный PoC vm_unaligned_copy_switch_race (CVE-2022-46689); opa334 и htrowii — grant_full_disk_access и funVnodeOverwrite2; leminlimez — MacDirtyCowSwift / Cowabunga / Cardinal.",
            links: [
                ("GitHub · ianbeer", "https://github.com/ianbeer"),
                ("GitHub · opa334", "https://github.com/opa334"),
                ("GitHub · leminlimez", "https://github.com/leminlimez")
            ]
        ),
        CreditsEntry(
            "KFD / libkfd",
            "Félix Poulin-Bélanger — оригинальный libkfd; opa334 — kernel read/write primitive и PoC.",
            links: [
                ("GitHub · felix-pb", "https://github.com/felix-pb"),
                ("GitHub · opa334", "https://github.com/opa334")
            ]
        ),
        CreditsEntry(
            "Escape / Erosion",
            "jailbreakdotparty — Erosion sandbox escape и PartyUI. Лицензии GPL-3.0 / MIT.",
            links: [("GitHub · jailbreakdotparty", "https://github.com/jailbreakdotparty")]
        ),
        CreditsEntry(
            "Airlift / AirliftFFI",
            "Airlift contributors — Rust FFI и AirLift transport; Jackson Coxson — idevice и mobilebackup2 FFI. Лицензия MIT.",
            links: [("GitHub · jkcoxson/idevice", "https://github.com/jkcoxson/idevice")]
        ),
        CreditsEntry(
            "BookRestore",
            "Интеграция BookRestore и restore-транспорта для данных приложения «Книги» на базе idevice/mobilebackup2."
        ),
        CreditsEntry(
            "DarkSword",
            "DarkSword contributors и LARA — kernel vulnerability и sandbox utility для iOS 17.0–18.7.1 / 26.0–26.0.1.",
            links: [("GitHub · rooootdev/lara", "https://github.com/rooootdev/lara")]
        ),
        CreditsEntry(
            "Dopamine",
            "Lars Fröder (opa334) и contributors — kernel-эксплойты ClearSword, DarkSword, KFD, Titan, momentarius, dmaFail, badRecovery, weightBufs, multicast_bytecopy, libjailbreak и XPF. Лицензия MIT.",
            links: [("GitHub · opa334/Dopamine", "https://github.com/opa334/Dopamine")]
        ),
        CreditsEntry(
            "Jailbreak / Root",
            "Прямая запись системных файлов в режиме jailbreak/Root; подход вдохновлён ResSet16."
        )
    ]

    private let libraryCredits: [CreditsEntry] = [
        CreditsEntry(
            "LARA",
            "rooootdev и contributors — база проекта, из которой вырос Swiss Knife. Лицензия AGPL-3.0.",
            links: [("GitHub · rooootdev/lara", "https://github.com/rooootdev/lara")]
        ),
        CreditsEntry(
            "ChOma / XPF / RootHideManagerApp / libgrabkernel2",
            "opa334, RootHide (roothide) и Alfie CG (alfiecg24) — патчинг, process management и извлечение kernelcache. Лицензии MIT.",
            links: [
                ("GitHub · opa334", "https://github.com/opa334"),
                ("GitHub · roothide", "https://github.com/roothide"),
                ("GitHub · alfiecg24", "https://github.com/alfiecg24")
            ]
        ),
        CreditsEntry(
            "ZIPFoundation",
            "Thomas Zoechling (weichsel) — работа с ZIP-архивами. Лицензия MIT.",
            links: [("GitHub · weichsel/ZIPFoundation", "https://github.com/weichsel/ZIPFoundation")]
        ),
        CreditsEntry(
            "VariableBlur / VariableBlurView",
            "Nikita Starshinov (nikstar) и Janum Trivedi (jtrivedi) — размытие интерфейса. Лицензия MIT.",
            links: [
                ("GitHub · nikstar/VariableBlur", "https://github.com/nikstar/VariableBlur"),
                ("GitHub · jtrivedi/VariableBlurView", "https://github.com/jtrivedi/VariableBlurView")
            ]
        ),
        CreditsEntry(
            "XNU references",
            "Apple OSS Distributions — константы и структуры из заголовков XNU.",
            links: [("GitHub · apple-oss-distributions/xnu", "https://github.com/apple-oss-distributions/xnu")]
        ),
        CreditsEntry(
            "ipsw",
            "blacktop — утилита для извлечения kernelcache.",
            links: [("GitHub · blacktop/ipsw", "https://github.com/blacktop/ipsw")]
        ),
        CreditsEntry(
            "AppInstaller iOS",
            "Помощь с kernel offsets."
        ),
        CreditsEntry(
            "0xJohnny",
            "Реализация OTA Update Disabler.",
            links: [("GitHub · 0xJohnny", "https://github.com/0xJohnny")]
        ),
        CreditsEntry(
            "mapix3",
            "Помощь с depth effect для обоев на iOS 27.",
            links: [("GitHub · mapix3", "https://github.com/mapix3")]
        ),
        CreditsEntry(
            "ResSet16 / ResSet27",
            "sourcelocation и Jond-ie — референсы для кастомного разрешения, persistence и restore.",
            links: [
                ("GitHub · sourcelocation/ResSet16", "https://github.com/sourcelocation/ResSet16"),
                ("GitHub · Jond-ie/ResSet27", "https://github.com/Jond-ie/ResSet27")
            ]
        ),
        CreditsEntry(
            "DeviceKit / iOS Resolution",
            "Каталог идентификаторов устройств и размеров дисплеев.",
            links: [
                ("GitHub · devicekit/DeviceKit", "https://github.com/devicekit/DeviceKit"),
                ("ios-resolution.com", "https://www.ios-resolution.com/")
            ]
        ),
        CreditsEntry(
            "Каталоги контента",
            "SerStars — Nugget-Wallpapers; CAPlayground — анимированные обои; neonmodder123 — темы код-пароля; leminlimez — Cowabunga-explore-repo.",
            links: [
                ("GitHub · SerStars", "https://github.com/SerStars"),
                ("GitHub · CAPlayground", "https://github.com/CAPlayground"),
                ("GitHub · neonmodder123", "https://github.com/neonmodder123"),
                ("GitHub · leminlimez", "https://github.com/leminlimez")
            ]
        ),
        CreditsEntry(
            L("Nofy"),
            L("Nofy — автор проекта Swiss Knife Fork."),
            links: [
                (L("Telegram · @nofytech"), "https://t.me/nofytech"),
                (L("GitHub · nofy541"), "https://github.com/nofy541")
            ]
        )
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ownerCard
                if betaContributors.isEmpty {
                    contributorCard
                } else {
                    betaContributorsCard
                }
                creditsSection(title: "Эксплоиты и движки", icon: "bolt.shield.fill", entries: exploitCredits)
                creditsSection(title: "Библиотеки, инструменты и данные", icon: "shippingbox.fill", entries: libraryCredits)
                communityCard
                footerNote
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Owner

    private var ownerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.18))
                    Image(systemName: "crown.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Werpon2k16")
                        .font(.title2.weight(.bold))
                        .foregroundColor(.white)
                    Text("Владелец и основной разработчик")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white.opacity(0.92))
                }
            }

            Text("Сделал базу проекта, основные фичи, движки эксплойтов, интерфейс и локализацию. Развивает и поддерживает Swiss Knife.")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.95))
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                ownerLink("GitHub · werpon2k16", systemImage: "chevron.left.forwardslash.chevron.right", url: "https://github.com/werpon2k16")
                ownerLink("Telegram · @iosfreedom", systemImage: "paperplane.fill", url: "https://t.me/iosfreedom")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color.blue, Color(red: 0.08, green: 0.36, blue: 0.92)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.blue.opacity(0.25), radius: 12, x: 0, y: 6)
    }

    private func ownerLink(_ title: String, systemImage: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    // MARK: - Contributor

    private var contributorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.12))
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.blue)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text("GhostLilyy")
                        .font(.headline)
                    Text("Дополнительные фичи и багфиксы")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Text("Добавлял небольшие фичи и исправления: настройку разрешения экрана, замену изображения карт «Кошелька» и фиксы восстановления.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                contributorLink("GitHub · ghstlilyy", systemImage: "chevron.left.forwardslash.chevron.right", url: "https://github.com/ghstlilyy")
                contributorLink("Telegram · @ghostlilyy", systemImage: "paperplane.fill", url: "https://t.me/ghostlilyy")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color(.separator).opacity(0.35), lineWidth: 0.5)
        )
    }

    private func contributorLink(_ title: String, systemImage: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundColor(.blue)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.blue.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var betaContributorsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.12))
                    Image(systemName: "person.3.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.blue)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Участники беты")
                        .font(.headline)
                    Text("Кто что добавил в этот билд")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            ForEach(Array(betaContributors.enumerated()), id: \.element.id) { index, contributor in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Text(contributor.name)
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        if let urlString = contributor.url, let url = URL(string: urlString) {
                            Link(destination: url) {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                                    Text("GitHub")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.blue)
                            }
                        }
                    }

                    ForEach(contributor.changes.prefix(10), id: \.self) { change in
                        HStack(alignment: .top, spacing: 7) {
                            Text("•")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.blue)
                            Text(change)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if index < betaContributors.count - 1 {
                    Divider()
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.blue.opacity(0.25), lineWidth: 0.8)
        )
    }

    // MARK: - Credit sections

    private func creditsSection(title: String, icon: String, entries: [CreditsEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.blue)
                Text(title)
                    .font(.headline)
            }
            .padding(.leading, 4)

            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    CreditsEntryRow(entry: entry)
                    if index < entries.count - 1 {
                        Divider()
                            .padding(.horizontal, 14)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color(.separator).opacity(0.35), lineWidth: 0.5)
            )
        }
    }

    // MARK: - Community & footer

    private var communityCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "heart.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.red)

            Text("Спасибо сообществу @iosfreedom")
                .font(.headline)
                .multilineTextAlignment(.center)

            Text("Отдельная благодарность всем тестировщикам, переводчикам, авторам баг-репортов и участникам сообщества за помощь, обратную связь и поддержку проекта.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Link(destination: URL(string: "https://t.me/iosfreedom")!) {
                HStack(spacing: 8) {
                    Image(systemName: "paperplane.fill")
                    Text("t.me/iosfreedom")
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold))
                }
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(.blue)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.blue.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(.separator).opacity(0.35), lineWidth: 0.5)
        )
    }

    private var footerNote: some View {
        Text("Если вы разработчик, внёсший вклад в проект, добавьте себя сюда.")
            .font(.footnote)
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
    }
}

private struct CreditsEntryRow: View {
    let entry: CreditsEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.name)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.primary)

            Text(entry.role)
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !entry.links.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entry.links) { link in
                        Link(destination: link.url) {
                            HStack(spacing: 5) {
                                Image(systemName: "link")
                                    .font(.caption2.weight(.semibold))
                                Text(link.title)
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundColor(.blue)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
