import SwiftUI

/// Conversación por turnos o con interrupción. La animación sigue el micrófono o las palabras que ella dice.
struct ConversationScreen: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = ConversationSession()
    @State private var queued: String?

    var body: some View {
        ZStack {
            VK.bg.ignoresSafeArea()
            VStack(spacing: VK.Space.l) {
                header
                Spacer(minLength: 0)
                TalkOrb(level: session.level, phase: session.snapshot.phase, mode: session.snapshot.mode)
                status
                transcript
                Spacer(minLength: 0)
                modes
                hangUp
            }
            .padding(VK.Space.l)
        }
        .onAppear { open() }
        .onDisappear {
            app.conversationOpen = false
            session.hangUp()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            session.hangUp()
            dismiss()
        }
        .onChange(of: app.streamingText) { _, text in follow(text) }
        .onChange(of: app.busy) { _, busy in
            guard !busy else { return }
            if let waiting = queued {
                queued = nil
                app.send(waiting) {}
                return
            }
            guard session.snapshot.phase == .thinking || session.snapshot.phase == .speaking else { return }
            if let reply = spokenReply {
                let marked = app.farewellMarked
                app.farewellMarked = false
                session.noteReply(reply, marked: marked)
            } else {
                session.noteReplyEmpty()
            }
        }
    }

    /// Lo que ya se puede leer mientras el modelo escribe. Una búsqueda espera el final: hay que validar sus citas.
    private func follow(_ text: String) {
        guard app.busy, app.pendingSearch == nil, queued == nil else { return }
        session.noteStreaming(text)
    }

    private var spokenReply: String? {
        let messages = app.activeThread?.messages ?? []
        for message in messages.reversed() {
            if message.role == .assistant {
                let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : message.text
            }
            if message.role == .user { return nil }
        }
        return nil
    }

    private func open() {
        app.conversationOpen = true
        app.speech.stop()
        app.dictation.cancel()
        guard app.canAnswer else {
            session.message = "Primero importá un modelo en Modelos."
            return
        }
        session.onSend = { text in
            if app.busy {
                queued = text
                app.stop()
            } else {
                app.send(text) {}
            }
        }
        session.onHalt = {
            app.stop()
            app.speech.stop()
        }
        session.onEnded = {
            session.hangUp()
            dismiss()
        }
        session.cloud = app.speech.cloud
        session.begin(voiceID: app.voiceToRead, rate: app.voice.rate, echoCancel: app.smart.echoCancel)
    }

    private var header: some View {
        HStack {
            VenusMark(size: 28, working: session.snapshot.phase == .thinking)
            VStack(alignment: .leading, spacing: 0) {
                Text("Conversación").font(.headline.weight(.heavy)).foregroundStyle(VK.text)
                Text(session.snapshot.mode == .turns ? "Ella termina, después te escucha" : "Podés hablarle y la frenás")
                    .font(.caption).foregroundStyle(VK.muted)
            }
            Spacer()
        }
    }

    private var status: some View {
        Text(statusLine)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(VK.venusText)
    }

    private var statusLine: String {
        if let message = session.message { return message }
        switch session.snapshot.phase {
        case .listening: return "Te escucha"
        case .thinking: return "Está pensando"
        case .speaking: return "VESPER"
        }
    }

    private var transcript: some View {
        let live = session.snapshot.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = live.isEmpty ? session.snapshot.spoken : live
        return Text(shown.isEmpty ? " " : shown)
            .font(.title3)
            .foregroundStyle(live.isEmpty ? VK.muted : VK.text)
            .multilineTextAlignment(.center)
            .lineLimit(6)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .top)
    }

    private var modes: some View {
        HStack(spacing: VK.Space.s) {
            ForEach(ConversationMode.allCases, id: \.rawValue) { mode in
                Button(mode.label) { session.setMode(mode) }
                    .buttonStyle(VKButtonStyle(primary: session.snapshot.mode == mode))
            }
        }
    }

    private var hangUp: some View {
        Button {
            session.hangUp()
            dismiss()
        } label: {
            Label("Cortar", systemImage: "phone.down.fill")
        }
        .buttonStyle(VKButtonStyle())
        .accessibilityLabel("Cortar la conversación")
    }
}

private struct TalkOrb: View {
    var level: Float
    var phase: ConversationPhase
    var mode: ConversationMode

    var body: some View {
        let scale = 1 + CGFloat(min(1, max(0, level))) * 0.42
        let color: Color = phase == .speaking ? VK.venus : (phase == .listening ? VK.send : VK.muted)
        ZStack {
            Circle()
                .stroke(color.opacity(phase == .thinking ? 0.2 : 0.45), lineWidth: 2)
                .frame(width: 230, height: 230)
                .scaleEffect(phase == .thinking ? 1 : scale)
            Circle()
                .fill(color.opacity(0.18))
                .frame(width: 168, height: 168)
                .scaleEffect(scale)
            Circle()
                .fill(VK.starGradient)
                .frame(width: 96, height: 96)
            Image(systemName: phase == .speaking ? "waveform" : (phase == .thinking ? "ellipsis" : "mic.fill"))
                .font(.title.weight(.bold))
                .foregroundStyle(VK.onAccent)
        }
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityLabel(mode == .turns ? "Turnos" : "Interrumpir")
    }
}
