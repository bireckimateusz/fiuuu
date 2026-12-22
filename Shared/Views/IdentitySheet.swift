import SwiftUI

/// Asks whether the server is the one the user means. Nothing secret has been sent yet.
struct IdentitySheet: View {
    let question: IdentityQuestion
    let server: ServerProfile
    let trust: () -> Void
    let refuse: () -> Void

    @State private var hasCompared = false

    var body: some View {
        #if os(iOS)
        // The buttons stay in view when large text needs scrolling.
        ScrollView { details.padding(24) }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                actions.padding(.horizontal, 24).padding(.vertical, 16).background(Color(uiColor: .systemBackground))
            }
            .interactiveDismissDisabled()
        #else
        VStack(alignment: .leading, spacing: 16) {
            details
            actions
        }
        .padding(24)
        .frame(width: 480)
        .interactiveDismissDisabled()
        #endif
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: question.isChange ? "exclamationmark.shield.fill" : "checkmark.shield")
                .font(.title3.bold())
                .foregroundStyle(question.isChange ? AnyShapeStyle(Color.alarm) : AnyShapeStyle(.primary))
            Text(explanation)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Text(isKey ? tr("Odcisk klucza (\(question.identity.algorithm))", "Key fingerprint (\(question.identity.algorithm))") : tr("Odcisk certyfikatu", "Certificate fingerprint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ExactText(question.identity.fingerprint)
                    .font(.callout.monospaced())
                    .contextMenu { Button(tr("Kopiuj", "Copy")) { copyText(question.identity.fingerprint) } }
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))

            Text(tr("Hasło nie zostało wysłane.", "The password was not sent."))
                .font(.callout)
                .foregroundStyle(.secondary)

            if question.isChange {
                Toggle(tr("Odcisk zgadza się z tym od administratora", "The fingerprint matches the one from the administrator"), isOn: $hasCompared)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack { Spacer(); buttons }
            VStack(spacing: 8) { buttons }.frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(tr("Nie łącz", "Do Not Connect"), role: .cancel, action: refuse)
            .keyboardShortcut(.cancelAction)
            .buttonStyle(.bordered)
            #if os(iOS)
            .controlSize(.large)
            .buttonBorderShape(.roundedRectangle(radius: 12))
            #endif
        Button(question.isChange ? tr("Zaufaj nowej tożsamości", "Trust the New Identity") : tr("Zaufaj i połącz", "Trust and Connect"), action: trust)
            .buttonStyle(.mainAction)
            .disabled(question.isChange && !hasCompared)
    }

    private var isKey: Bool { server.protocolType == .sftp }

    private var title: String {
        question.isChange ? tr("Tożsamość serwera się zmieniła", "The server identity changed") : tr("Czy to właściwy serwer?", "Is this the right server?")
    }

    private var explanation: String {
        if question.isChange {
            return tr("\(server.host) przedstawia się inaczej niż poprzednio. Powodem może być wymiana serwera albo ktoś, kto podszywa się pod niego w sieci. Porównaj odcisk z administratorem, zanim pójdziesz dalej.", "\(server.host) identifies itself differently than before. The server may have been replaced, or someone on the network may be impersonating it. Compare the fingerprint with the administrator before you go on.")
        }
        switch question.identity.problem {
        case .firstContact:
            return tr("Łączysz się z \(server.host) pierwszy raz. Porównaj odcisk z tym, który podaje administrator lub panel hostingu. Fiuuu zapamięta go i ostrzeże, gdy się zmieni.", "This is your first connection to \(server.host). Compare the fingerprint with the one from the administrator or your hosting panel. Fiuuu will remember it and warn you when it changes.")
        case .untrustedIssuer:
            return tr("Certyfikat serwera \(server.host) nie pochodzi od zaufanego wystawcy. Na hostingu i serwerach NAS to częste. Porównaj odcisk z administratorem.", "The certificate of \(server.host) does not come from a trusted issuer. This is common on hosting and NAS servers. Compare the fingerprint with the administrator.")
        case .expired:
            return tr("Certyfikat serwera \(server.host) stracił ważność. Poproś administratora o odnowienie albo porównaj odcisk.", "The certificate of \(server.host) has expired. Ask the administrator to renew it, or compare the fingerprint.")
        case .wrongHost:
            return tr("Certyfikat jest wystawiony na inną nazwę niż \(server.host). Sprawdź adres serwera albo porównaj odcisk z administratorem.", "The certificate was issued for a different name than \(server.host). Check the server address, or compare the fingerprint with the administrator.")
        case .other:
            return tr("System nie potwierdził certyfikatu serwera \(server.host). Porównaj odcisk z administratorem.", "The system could not verify the certificate of \(server.host). Compare the fingerprint with the administrator.")
        }
    }
}

extension View {
    /// Shows the identity question of a browser when there is one.
    func identityQuestion(for browser: RemoteBrowser?) -> some View {
        sheet(item: Binding(get: { browser?.question }, set: { if $0 == nil, browser?.question != nil { browser?.refuse() } })) { question in
            if let browser {
                IdentitySheet(question: question, server: browser.profile) {
                    Task { await browser.trust(question) }
                } refuse: {
                    browser.refuse()
                }
                #if os(iOS)
                .presentationDetents(question.isChange ? [.large] : [.medium, .large])
                .presentationBackground(Color(uiColor: .systemBackground))
                #endif
            }
        }
    }
}
