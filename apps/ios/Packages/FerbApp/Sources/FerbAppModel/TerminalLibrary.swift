import FerbCore
import FerbMobile
import Foundation

// The phone library's terminal calls (ferb-mobile, T-1366; protocol section 6) as the app's TerminalApi: the
// library's records and callbacks mapped onto the app's own (TerminalApi.swift). The blocking calls run off the main
// thread as every library call does (FerbPhone.call, kb PHN-682); keys, pastes and sizes only queue, on one serial
// queue so they keep the order typed (FerbPhone.tellTerminal). Nothing of a session's bytes is kept or logged here.

extension LibraryPhone: TerminalApi {
    public func openTerminal(signer: Signer) async -> Outcome<TermList> {
        await phone.call { TermList(try $0.openTerminal(signer: signer)) }
    }

    public func terminalList() async -> Outcome<TermList> {
        await phone.call { TermList(try $0.terminalList()) }
    }

    public func watchTerminals(_ events: TermListEvents) async -> Outcome<TermStream> {
        let sink = ListSink(events)
        return await phone.call { m -> TermStream in LibraryStream(try m.watchTerminals(sink: sink)) }
    }

    public func createTerminal(cwd: String?, command: String?, cols: UInt16, rows: UInt16) async -> Outcome<TermSession> {
        await phone.call { TermSession(try $0.createTerminal(cwd: cwd, command: command, cols: cols, rows: rows)) }
    }

    public func attachTerminal(id: String, cols: UInt16, rows: UInt16, _ events: TermEvents) async -> Outcome<TermStream> {
        let sink = Sink(events)
        return await phone.call { m -> TermStream in LibraryStream(try m.attachTerminal(id: id, cols: cols, rows: rows, sink: sink)) }
    }

    public func terminalInput(id: String, text: String) {
        phone.tellTerminal { try $0.terminalInput(id: id, text: text) }
    }

    public func terminalPaste(id: String, text: String, submit: Bool) {
        phone.tellTerminal { try $0.terminalPaste(id: id, text: text, submit: submit) }
    }

    public func terminalResize(id: String, cols: UInt16, rows: UInt16) {
        phone.tellTerminal { try $0.terminalResize(id: id, cols: cols, rows: rows) }
    }

    public func terminalFit(id: String, fit: TermFit) async -> Outcome<TermSession> {
        let f = TerminalFit(fit)
        return await phone.call { TermSession(try $0.terminalFit(id: id, fit: f)) }
    }

    public func closeTerminal(id: String) async -> Outcome<Bool> {
        await phone.call { try $0.closeTerminal(id: id) }
    }

    public func leaveTerminal() async {
        _ = await phone.call { try $0.leaveTerminal() }
    }
}

/// The list's answers, passed on (the model posts them to the main queue in order).
private final class ListSink: TerminalListSink, @unchecked Sendable {
    private let events: TermListEvents
    init(_ events: TermListEvents) { self.events = events }
    func list(list: TerminalList) { events.list(TermList(list)) }
    func ended(code: String?, message: String?) { events.ended(code: code, message: message) }
}

/// One session's answers, passed on in the order they came.
private final class Sink: TerminalSink, @unchecked Sendable {
    private let events: TermEvents
    init(_ events: TermEvents) { self.events = events }
    func attached(session: TerminalSession) { events.attached(TermSession(session)) }
    func output(dataB64: String, replay: Bool) { events.output(base64: dataB64, replay: replay) }
    func replayed() { events.replayed() }
    func reset() { events.reset() }
    func changed(session: TerminalSession) { events.changed(TermSession(session)) }
    func exited(code: Int32?, by: String) { events.exited(code: code.map(Int.init), by: by) }
    func inputFailed(code: String, message: String) { events.inputFailed(code: code, message: message) }
    func ended(code: String?, message: String?) { events.ended(code: code, message: message) }
}

/// A library stream; closing it goes off the main thread like every call into the library (it is idempotent).
private final class LibraryStream: TermStream, @unchecked Sendable {
    private let stream: TerminalStream
    init(_ stream: TerminalStream) { self.stream = stream }
    func close() {
        let s = stream
        DispatchQueue.global(qos: .userInitiated).async { s.close() }
    }
}

extension TermFit {
    init(_ f: TerminalFit) {
        switch f {
        case .auto: self = .auto
        case .phone: self = .phone
        case .mac: self = .mac
        }
    }
}

extension TerminalFit {
    init(_ f: TermFit) {
        switch f {
        case .auto: self = .auto
        case .phone: self = .phone
        case .mac: self = .mac
        }
    }
}

extension TermSession {
    init(_ s: TerminalSession) {
        self.init(id: s.id, title: s.title, cwd: s.cwd, shortCwd: s.shortCwd, command: s.command, kind: s.kind, startedBy: s.startedBy,
                  app: s.app, tty: s.tty, cols: s.cols, rows: s.rows, fit: TermFit(s.fit), macAttached: s.macAttached, phones: s.phones,
                  alternateScreen: s.alternateScreen, bracketedPaste: s.bracketedPaste, createdMs: s.createdMs, activeMs: s.activeMs)
    }
}

extension TermUnwrapped {
    init(_ u: UnwrappedTerminal) {
        self.init(tty: u.tty, pid: u.pid, command: u.command, kind: u.kind, cwd: u.cwd, shortCwd: u.shortCwd, app: u.app)
    }
}

extension TermList {
    init(_ l: TerminalList) {
        self.init(sessions: l.sessions.map(TermSession.init), unwrapped: l.unwrapped.map(TermUnwrapped.init), hookInstalled: l.hookInstalled)
    }
}
