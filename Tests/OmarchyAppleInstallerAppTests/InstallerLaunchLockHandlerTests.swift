#if os(macOS)
  import Foundation
  import OmarchyAppleInstallerTrustCore
  import XCTest

  @testable import OmarchyAppleInstallerApp

  @MainActor
  final class InstallerLaunchLockHandlerTests: XCTestCase {
    private let packagedExecutable =
      "/Applications/Omarchy Installer.app/Contents/MacOS/OmarchyAppleInstallerApp"
    private let simulatorExecutable =
      "/Users/tester/omarchy-mac-installer/.build/debug/OmarchyAppleInstallerApp"
    private let lockFileURL = URL(
      fileURLWithPath: "/Users/tester/Library/Caches/org.omarchy.installer/instance.lock")

    func testSuccessfulAcquireReturnsLeaseWithoutAlertOrTermination() throws {
      let tempLock = try temporaryLockFile()
      var alerts: [InstallerLaunchAlert] = []
      var logged: [String] = []
      var terminated = false

      let handler = InstallerLaunchLockHandler(
        appName: "Omarchy Installer",
        currentProcess: .init(
          pid: 200,
          executablePath: packagedExecutable,
          bundleIdentifier: "org.omarchy.installer",
          isSimulation: false
        ),
        defaultLockFileURL: { tempLock },
        acquireLease: { try InstallerAppInstanceLease.acquire(at: $0) },
        resolveHolder: { _ in
          XCTFail("resolveHolder should not be called on successful acquire")
          return nil
        },
        activateHolder: { _ in
          XCTFail("activateHolder should not be called on successful acquire")
          return false
        },
        presentAlert: { alerts.append($0) },
        logError: { logged.append($0) },
        terminate: { terminated = true }
      )

      let lease = handler.acquireOrHandleFailure()
      defer { lease?.release() }

      XCTAssertNotNil(lease)
      XCTAssertTrue(alerts.isEmpty)
      XCTAssertTrue(logged.isEmpty)
      XCTAssertFalse(terminated)
    }

    func testAlreadyRunningWithMatchingRegularAppActivatesWithoutAlert() {
      let running = InstallerRunningInstance(
        pid: 101,
        executablePath: packagedExecutable,
        bundleIdentifier: "org.omarchy.installer",
        isRegularApp: true,
        isSimulation: false
      )
      var activated: [InstallerRunningInstance] = []
      var alerts: [InstallerLaunchAlert] = []
      var logged: [String] = []
      var terminated = false

      let handler = makeHandler(
        acquireError: .alreadyRunning,
        holder: running,
        activateResult: true,
        onActivate: { activated.append($0) },
        onAlert: { alerts.append($0) },
        onLog: { logged.append($0) },
        onTerminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertEqual(activated, [running])
      XCTAssertTrue(alerts.isEmpty)
      XCTAssertEqual(logged.count, 1)
      XCTAssertTrue(logged[0].contains("alreadyRunning"))
      XCTAssertTrue(terminated)
    }

    func testAlreadyRunningWithFailedActivationShowsAlertWithPathAndPID() {
      let running = InstallerRunningInstance(
        pid: 101,
        executablePath: packagedExecutable,
        bundleIdentifier: "org.omarchy.installer",
        isRegularApp: true,
        isSimulation: false
      )
      var activated: [InstallerRunningInstance] = []
      var alerts: [InstallerLaunchAlert] = []
      var terminated = false

      let handler = makeHandler(
        acquireError: .alreadyRunning,
        holder: running,
        activateResult: false,
        onActivate: { activated.append($0) },
        onAlert: { alerts.append($0) },
        onLog: { _ in },
        onTerminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertEqual(activated, [running])
      XCTAssertEqual(alerts.count, 1)
      XCTAssertEqual(alerts[0].title, "Omarchy Installer is already running")
      XCTAssertEqual(alerts[0].style, .warning)
      XCTAssertTrue(alerts[0].message.contains(packagedExecutable))
      XCTAssertTrue(alerts[0].message.contains("PID 101"))
      XCTAssertTrue(terminated)
    }

    func testAlreadyRunningWithBareSimulatorHolderShowsAlertInsteadOfActivating() {
      // Even when a bare debug simulator promotes itself to .regular, a packaged
      // launch must not silently activate that different build/mode.
      let simulator = InstallerRunningInstance(
        pid: 4321,
        executablePath: simulatorExecutable,
        bundleIdentifier: nil,
        isRegularApp: true,
        isSimulation: true
      )
      var activated = false
      var alerts: [InstallerLaunchAlert] = []
      var terminated = false

      let handler = makeHandler(
        acquireError: .alreadyRunning,
        holder: simulator,
        activateResult: true,
        onActivate: { _ in activated = true },
        onAlert: { alerts.append($0) },
        onLog: { _ in },
        onTerminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertFalse(activated)
      XCTAssertEqual(alerts.count, 1)
      XCTAssertEqual(alerts[0].title, "Omarchy Installer is already running")
      XCTAssertTrue(alerts[0].message.contains("simulation"))
      XCTAssertTrue(alerts[0].message.contains(simulatorExecutable))
      XCTAssertTrue(alerts[0].message.contains("PID 4321"))
      XCTAssertTrue(terminated)
    }

    func testAlreadyRunningWithHeadlessOrNonRegularHolderShowsAlertWithPathAndPID() {
      let headless = InstallerRunningInstance(
        pid: 3333,
        executablePath: packagedExecutable,
        bundleIdentifier: "org.omarchy.installer",
        isRegularApp: false,
        isSimulation: false
      )
      var activated = false
      var alerts: [InstallerLaunchAlert] = []
      var terminated = false

      let handler = makeHandler(
        acquireError: .alreadyRunning,
        holder: headless,
        activateResult: true,
        onActivate: { _ in activated = true },
        onAlert: { alerts.append($0) },
        onLog: { _ in },
        onTerminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertFalse(activated)
      XCTAssertEqual(alerts.count, 1)
      XCTAssertTrue(alerts[0].message.contains(packagedExecutable))
      XCTAssertTrue(alerts[0].message.contains("PID 3333"))
      XCTAssertTrue(terminated)
    }

    func testAlreadyRunningIgnoresSelfPIDAndFallsBackToGenericAlert() {
      let selfHolder = InstallerRunningInstance(
        pid: 200,
        executablePath: packagedExecutable,
        bundleIdentifier: "org.omarchy.installer",
        isRegularApp: true,
        isSimulation: false
      )
      var activated = false
      var alerts: [InstallerLaunchAlert] = []
      var terminated = false

      let handler = makeHandler(
        currentPID: 200,
        acquireError: .alreadyRunning,
        holder: selfHolder,
        activateResult: true,
        onActivate: { _ in activated = true },
        onAlert: { alerts.append($0) },
        onLog: { _ in },
        onTerminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertFalse(activated)
      XCTAssertEqual(alerts.count, 1)
      XCTAssertFalse(alerts[0].message.contains("PID 200"))
      XCTAssertTrue(alerts[0].message.contains(lockFileURL.path))
      XCTAssertTrue(terminated)
    }

    func testAlreadyRunningWithDifferentPackagedCopyShowsAlertWithPathAndPID() {
      let otherCopy = InstallerRunningInstance(
        pid: 5555,
        executablePath:
          "/Users/tester/Downloads/Omarchy Installer.app/Contents/MacOS/OmarchyAppleInstallerApp",
        bundleIdentifier: "org.omarchy.installer",
        isRegularApp: true,
        isSimulation: false
      )
      var activated = false
      var alerts: [InstallerLaunchAlert] = []
      var terminated = false

      let handler = makeHandler(
        acquireError: .alreadyRunning,
        holder: otherCopy,
        activateResult: true,
        onActivate: { _ in activated = true },
        onAlert: { alerts.append($0) },
        onLog: { _ in },
        onTerminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertFalse(activated)
      XCTAssertEqual(alerts.count, 1)
      XCTAssertTrue(alerts[0].message.contains("/Users/tester/Downloads/Omarchy Installer.app"))
      XCTAssertTrue(alerts[0].message.contains("PID 5555"))
      XCTAssertTrue(terminated)
    }

    func testAlreadyRunningWithPIDOnlyHolderShowsAlertWithPID() {
      let pidOnly = InstallerRunningInstance(
        pid: 6161,
        executablePath: nil,
        bundleIdentifier: nil,
        isRegularApp: false,
        isSimulation: false
      )
      var activated = false
      var alerts: [InstallerLaunchAlert] = []
      var terminated = false

      let handler = makeHandler(
        acquireError: .alreadyRunning,
        holder: pidOnly,
        activateResult: true,
        onActivate: { _ in activated = true },
        onAlert: { alerts.append($0) },
        onLog: { _ in },
        onTerminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertFalse(activated)
      XCTAssertEqual(alerts.count, 1)
      XCTAssertTrue(alerts[0].message.contains("PID 6161"))
      XCTAssertTrue(terminated)
    }

    func testAlreadyRunningWithUnknownHolderShowsGenericAlert() {
      var activated = false
      var alerts: [InstallerLaunchAlert] = []
      var terminated = false

      let handler = makeHandler(
        acquireError: .alreadyRunning,
        holder: nil,
        activateResult: true,
        onActivate: { _ in activated = true },
        onAlert: { alerts.append($0) },
        onLog: { _ in },
        onTerminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertFalse(activated)
      XCTAssertEqual(alerts.count, 1)
      XCTAssertEqual(alerts[0].title, "Omarchy Installer is already running")
      XCTAssertEqual(alerts[0].style, .warning)
      XCTAssertTrue(alerts[0].message.contains(lockFileURL.path))
      XCTAssertTrue(terminated)
    }

    func testUnsafeLockPathFromAcquireShowsStartupFailureAlertAndLogs() {
      var resolved = false
      var alerts: [InstallerLaunchAlert] = []
      var logged: [String] = []
      var terminated = false

      let handler = InstallerLaunchLockHandler(
        appName: "Omarchy Installer",
        currentProcess: .init(
          pid: 200,
          executablePath: packagedExecutable,
          bundleIdentifier: "org.omarchy.installer",
          isSimulation: false
        ),
        defaultLockFileURL: { self.lockFileURL },
        acquireLease: { _ in throw InstallerAppInstanceLeaseError.unsafeLockPath },
        resolveHolder: { _ in
          resolved = true
          return nil
        },
        activateHolder: { _ in false },
        presentAlert: { alerts.append($0) },
        logError: { logged.append($0) },
        terminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertFalse(resolved)
      XCTAssertEqual(alerts.count, 1)
      XCTAssertEqual(alerts[0].title, "Omarchy Installer couldn’t start")
      XCTAssertEqual(alerts[0].style, .critical)
      XCTAssertTrue(alerts[0].message.contains(lockFileURL.path))
      XCTAssertTrue(alerts[0].message.contains("safe"))
      XCTAssertEqual(logged.count, 1)
      XCTAssertTrue(logged[0].contains("unsafeLockPath"))
      XCTAssertTrue(terminated)
    }

    func testUnsafeLockPathFromDefaultURLResolutionShowsStartupFailureAlert() {
      var alerts: [InstallerLaunchAlert] = []
      var logged: [String] = []
      var terminated = false

      let handler = InstallerLaunchLockHandler(
        appName: "Omarchy Installer",
        currentProcess: .init(
          pid: 200,
          executablePath: packagedExecutable,
          bundleIdentifier: "org.omarchy.installer",
          isSimulation: false
        ),
        defaultLockFileURL: { throw InstallerAppInstanceLeaseError.unsafeLockPath },
        acquireLease: { _ in
          XCTFail("acquireLease should not run when defaultLockFileURL fails")
          throw InstallerAppInstanceLeaseError.systemCallFailed
        },
        resolveHolder: { _ in nil },
        activateHolder: { _ in false },
        presentAlert: { alerts.append($0) },
        logError: { logged.append($0) },
        terminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertEqual(alerts.count, 1)
      XCTAssertEqual(alerts[0].title, "Omarchy Installer couldn’t start")
      XCTAssertEqual(alerts[0].style, .critical)
      XCTAssertTrue(alerts[0].message.contains("Caches"))
      XCTAssertEqual(logged.count, 1)
      XCTAssertTrue(terminated)
    }

    func testSystemCallFailedShowsStartupFailureAlertAndLogs() {
      var alerts: [InstallerLaunchAlert] = []
      var logged: [String] = []
      var terminated = false

      let handler = makeHandler(
        acquireError: .systemCallFailed,
        holder: nil,
        activateResult: false,
        onActivate: { _ in XCTFail("activateHolder should not run on systemCallFailed") },
        onAlert: { alerts.append($0) },
        onLog: { logged.append($0) },
        onTerminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertEqual(alerts.count, 1)
      XCTAssertEqual(alerts[0].title, "Omarchy Installer couldn’t start")
      XCTAssertEqual(alerts[0].style, .critical)
      XCTAssertTrue(alerts[0].message.contains(lockFileURL.path))
      XCTAssertTrue(alerts[0].message.contains("open or lock"))
      XCTAssertEqual(logged.count, 1)
      XCTAssertTrue(logged[0].contains("systemCallFailed"))
      XCTAssertTrue(terminated)
    }

    func testRealContendedLockFileSurfacesSimulatorHolderMetadataInAlert() throws {
      let tempLock = try temporaryLockFile()
      let simulatorHolder = InstallerAppInstanceLeaseHolder(
        pid: 6543,
        executablePath: simulatorExecutable,
        bundleIdentifier: nil,
        isSimulation: true
      )
      let existingLease = try InstallerAppInstanceLease.acquire(
        at: tempLock,
        holder: simulatorHolder
      )
      defer { existingLease.release() }

      var alerts: [InstallerLaunchAlert] = []
      var terminated = false

      let handler = InstallerLaunchLockHandler(
        appName: "Omarchy Installer",
        currentProcess: .init(
          pid: 9876,
          executablePath: packagedExecutable,
          bundleIdentifier: "org.omarchy.installer",
          isSimulation: false
        ),
        defaultLockFileURL: { tempLock },
        acquireLease: { try InstallerAppInstanceLease.acquire(at: $0) },
        resolveHolder: { lockFile in
          guard
            let live = InstallerAppInstanceLease.readLiveHolder(
              at: lockFile,
              currentPID: 9876,
              executablePathForPID: { pid in
                pid == 6543 ? self.simulatorExecutable : nil
              }
            )
          else {
            return nil
          }
          return InstallerRunningInstance(
            pid: live.pid,
            executablePath: live.executablePath,
            bundleIdentifier: live.bundleIdentifier,
            isRegularApp: true,
            isSimulation: live.isSimulation
          )
        },
        activateHolder: { _ in
          XCTFail("Different simulator build should not be silently activated")
          return true
        },
        presentAlert: { alerts.append($0) },
        logError: { _ in },
        terminate: { terminated = true }
      )

      XCTAssertNil(handler.acquireOrHandleFailure())
      XCTAssertEqual(alerts.count, 1)
      XCTAssertTrue(alerts[0].message.contains(simulatorExecutable))
      XCTAssertTrue(alerts[0].message.contains("PID 6543"))
      XCTAssertTrue(terminated)
    }

    private func makeHandler(
      currentPID: pid_t = 200,
      acquireError: InstallerAppInstanceLeaseError,
      holder: InstallerRunningInstance?,
      activateResult: Bool,
      onActivate: @escaping (InstallerRunningInstance) -> Void,
      onAlert: @escaping (InstallerLaunchAlert) -> Void,
      onLog: @escaping (String) -> Void,
      onTerminate: @escaping () -> Void
    ) -> InstallerLaunchLockHandler {
      InstallerLaunchLockHandler(
        appName: "Omarchy Installer",
        currentProcess: .init(
          pid: currentPID,
          executablePath: packagedExecutable,
          bundleIdentifier: "org.omarchy.installer",
          isSimulation: false
        ),
        defaultLockFileURL: { self.lockFileURL },
        acquireLease: { _ in throw acquireError },
        resolveHolder: { _ in holder },
        activateHolder: { candidate in
          onActivate(candidate)
          return activateResult
        },
        presentAlert: onAlert,
        logError: onLog,
        terminate: onTerminate
      )
    }

    private func temporaryLockFile() throws -> URL {
      let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700]
      )
      addTeardownBlock {
        try? FileManager.default.removeItem(at: directory)
      }
      return directory.appendingPathComponent("instance.lock", isDirectory: false)
    }
  }
#endif
