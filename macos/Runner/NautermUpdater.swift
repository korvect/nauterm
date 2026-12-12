import Foundation
import Network
import Sparkle

// The clients download and verify the archive. Sparkle independently checks
// the appcast signature and handles replacement, termination and relaunch.
@MainActor
@objc(NautermUpdater)
final class NautermUpdater: NSObject {
  private let driver = NautermUpdateDriver(hostBundle: .main, delegate: nil)
  private lazy var updater = SPUUpdater(
    hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: driver
  )

  @objc func start() -> Bool {
    do {
      try updater.start()
      return true
    } catch {
      NSLog("Sparkle initialization failed: %@", error.localizedDescription)
      return false
    }
  }

  @objc func checkForUpdates() {
    if updater.canCheckForUpdates { updater.checkForUpdates() }
  }

  @objc(prepareUpdate:archive:completion:)
  func prepareUpdate(_ identifier: String, archive: String, completion: @escaping (String?) -> Void) {
    if driver.preparedIdentifier == identifier {
      completion(nil)
      return
    }
    guard !updater.sessionInProgress, driver.pending == nil else {
      completion("An update is already in progress.")
      return
    }
    driver.pending = Pending(identifier: identifier, archive: URL(fileURLWithPath: archive), completion: completion)
    updater.checkForUpdatesInBackground()
  }

  @objc func cancelPreparedUpdate() {
    driver.cancel()
  }

  @objc func restartToUpdate() -> Bool {
    driver.restart()
  }
}

private struct Pending {
  let identifier: String
  let archive: URL
  let completion: (String?) -> Void
  var error: String?
  var cancelled = false
}

@MainActor
private final class NautermUpdateDriver: SPUStandardUserDriver, SPUUpdaterDelegate {
  var pending: Pending?
  private(set) var preparedIdentifier: String?
  private var prepared: ((SPUUserUpdateChoice) -> Void)?
  private var retry: (() -> Void)?
  private var source: ArchiveSource?
  private var cancelDownload: (() -> Void)?
  private var showingProgress = false

  func restart() -> Bool {
    if let prepared {
      self.prepared = nil
      prepared(.install)
    } else if let retry {
      retry()
    } else {
      return false
    }
    return true
  }

  func cancel() {
    pending?.cancelled = true
    cancelDownload?()
    if let prepared {
      self.prepared = nil
      preparedIdentifier = nil
      // At showReady, .skip only cancels this installation. It does not
      // skip the version for future checks. .dismiss would still install.
      prepared(.skip)
    }
  }

  override func showUpdateFound(
    with item: SUAppcastItem, state: SPUUserUpdateState,
    reply: @escaping (SPUUserUpdateChoice) -> Void
  ) {
    guard let pending else {
      super.showUpdateFound(with: item, state: state, reply: reply)
      return
    }
    let version = item.displayVersionString
    guard !pending.cancelled,
          pending.identifier == version || pending.identifier == "\(version)+\(item.versionString)",
          !item.isInformationOnlyUpdate, !item.isMajorUpgrade,
          item.signingValidationStatus != .failed else {
      self.pending?.error = "The requested update is unavailable in the Sparkle feed."
      reply(.dismiss)
      return
    }
    if state.stage == .installing {
      showReady(toInstallAndRelaunch: reply)
      return
    }
    guard item.fileURL?.lastPathComponent == pending.archive.lastPathComponent else {
      self.pending?.error = "The archive does not match the Sparkle feed."
      reply(.dismiss)
      return
    }
    do {
      let source = try ArchiveSource(archive: pending.archive)
      self.source = source
      source.start { [weak self] ready in
        guard ready, self?.pending?.cancelled == false else {
          self?.pending?.error = "Cannot open the downloaded archive."
          reply(.dismiss)
          return
        }
        reply(.install)
      }
    } catch {
      self.pending?.error = error.localizedDescription
      reply(.dismiss)
    }
  }

  func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
    if let url = source?.url { request.url = url }
  }

  override func showDownloadInitiated(cancellation: @escaping () -> Void) {
    guard let pending else {
      super.showDownloadInitiated(cancellation: cancellation)
      return
    }
    cancelDownload = cancellation
    if pending.cancelled { cancellation() }
  }

  override func showDownloadDidStartExtractingUpdate() {
    cancelDownload = nil
    source = nil
    if pending == nil || showingProgress { super.showDownloadDidStartExtractingUpdate() }
  }

  override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
    guard let pending else {
      super.showReady(toInstallAndRelaunch: reply)
      return
    }
    if pending.cancelled {
      reply(.skip)
      return
    }
    prepared = reply
    preparedIdentifier = pending.identifier
    self.pending = nil
    pending.completion(nil)
    if showingProgress { presentRestart() }
  }

  private func presentRestart() {
    super.showReady(toInstallAndRelaunch: { [weak self] choice in
      if choice == .install { _ = self?.restart() }
    })
  }

  override func showUpdateInFocus() {
    if prepared != nil && !showingProgress {
      showingProgress = true
      presentRestart()
    } else if pending != nil && !showingProgress {
      showingProgress = true
      super.showDownloadDidStartExtractingUpdate()
    } else {
      super.showUpdateInFocus()
    }
  }

  override func showInstallingUpdate(
    withApplicationTerminated terminated: Bool, retryTerminatingApplication retry: @escaping () -> Void
  ) {
    if !terminated && preparedIdentifier != nil { self.retry = retry }
    super.showInstallingUpdate(withApplicationTerminated: terminated, retryTerminatingApplication: retry)
  }

  override func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
    if pending != nil && !showingProgress { acknowledgement() }
    else { super.showUpdaterError(error, acknowledgement: acknowledgement) }
  }

  func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
    let pending = self.pending
    self.pending = nil
    source = nil
    cancelDownload = nil
    prepared = nil
    preparedIdentifier = nil
    retry = nil
    showingProgress = false
    pending?.completion(pending?.error ?? error?.localizedDescription ?? "Update preparation stopped.")
  }
}

// Sparkle accepts only HTTP(S) downloads. Give its downloader a one-use,
// loopback-only URL for the exact archive, without fetching it twice.
private final class ArchiveSource {
  private let listener: NWListener
  private let path: String
  private let archive: URL
  private(set) var url: URL?

  init(archive: URL) throws {
    self.archive = archive
    path = "/\(UUID().uuidString)/\(archive.lastPathComponent)"
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: parameters)
  }

  deinit { listener.cancel() }

  func start(_ completion: @escaping (Bool) -> Void) {
    listener.stateUpdateHandler = { [weak self] state in
      guard let self else { return }
      switch state {
      case .ready:
        if let port = self.listener.port {
          self.url = URL(string: "http://127.0.0.1:\(port.rawValue)\(self.path)")
        }
      case .failed: break
      default: return
      }
      self.listener.stateUpdateHandler = nil
      completion(self.url != nil)
    }
    listener.newConnectionHandler = { [weak self] connection in
      guard let self else { connection.cancel(); return }
      let request = Data("GET \(self.path) HTTP/1.1\r\n".utf8)
      connection.start(queue: .global(qos: .utility))
      connection.receive(minimumIncompleteLength: request.count, maximumLength: 8192) {
        [weak self] data, _, _, _ in
        guard let self, data?.starts(with: request) == true,
              let bytes = try? Data(contentsOf: self.archive, options: .mappedIfSafe) else {
          connection.cancel()
          return
        }
        self.listener.cancel()
        let headers = "HTTP/1.1 200 OK\r\nContent-Type: application/zip\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(headers.utf8), completion: .idempotent)
        connection.send(content: bytes, contentContext: .finalMessage, completion: .contentProcessed { _ in
          connection.cancel()
        })
      }
    }
    listener.start(queue: .main)
  }
}
