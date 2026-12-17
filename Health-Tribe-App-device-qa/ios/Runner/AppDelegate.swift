import Flutter
import Contacts
import MapKit
import Network
import UIKit
import UserNotifications
import ObjectiveC

private func noopSynchronizeMethod(self: AnyObject, _cmd: Selector) {
  // No-op to fix MLKit/GoogleUtilities -[GULUserDefaults synchronize] crash on iOS
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let contactsChannelName = "health_tribe_app/device_contacts"
  private var privacyView: UIView?
  private var privacyChannel: FlutterMethodChannel?

  override init() {
    super.init()
    AppDelegate.applySynchronizeFix()
  }

  static func applySynchronizeFix() {
    let sel = sel_registerName("synchronize")
    let imp = unsafeBitCast(noopSynchronizeMethod as (@convention(c) (AnyObject, Selector) -> Void), to: IMP.self)
    
    // 1. Add to NSObject so all Objective-C objects/classes inherit -synchronize
    if class_getInstanceMethod(NSObject.self, sel) == nil {
      class_addMethod(NSObject.self, sel, imp, "v@:")
    }
    
    // 2. Also explicitly attach to GULUserDefaults if loaded
    if let cls = objc_getClass("GULUserDefaults") as? AnyClass {
      if class_getInstanceMethod(cls, sel) == nil {
        class_addMethod(cls, sel, imp, "v@:")
      }
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AppDelegate.applySynchronizeFix()
    registerNotificationCategories()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func registerNotificationCategories() {
    if #available(iOS 15.0, *) {
      let snapAction = UNNotificationAction(
        identifier: "snap_meal",
        title: "Snap meal",
        options: [.foreground],
        icon: UNNotificationActionIcon(templateImageName: "shutter")
      )
      let voiceAction = UNNotificationAction(
        identifier: "voice_log",
        title: "Voice log",
        options: [.foreground],
        icon: UNNotificationActionIcon(systemImageName: "mic.fill")
      )
      let skipAction = UNNotificationAction(
        identifier: "skip_reminder",
        title: "Skip",
        options: []
      )
      let mealCategory = UNNotificationCategory(
        identifier: "meal_reminder_category",
        actions: [snapAction, voiceAction, skipAction],
        intentIdentifiers: [],
        options: [.customDismissAction]
      )
      UNUserNotificationCenter.current().getNotificationCategories { existingCategories in
        var updated = existingCategories
        updated.insert(mealCategory)
        UNUserNotificationCenter.current().setNotificationCategories(updated)
      }
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let messenger = engineBridge.applicationRegistrar.messenger()
    let contactsChannel = FlutterMethodChannel(
      name: contactsChannelName,
      binaryMessenger: messenger
    )
    contactsChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "getContacts" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.readContacts(result: result)
    }

    let connectivityCheckChannel = FlutterMethodChannel(
      name: "com.healthtribe.app/connectivity_check",
      binaryMessenger: messenger
    )
    connectivityCheckChannel.setMethodCallHandler { call, result in
      guard call.method == "hasConnection" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let probe = NWPathMonitor()
      let queue = DispatchQueue(label: "com.healthtribe.app.connectivity.check")
      var replied = false
      probe.pathUpdateHandler = { path in
        guard !replied else { return }
        replied = true
        probe.cancel()
        DispatchQueue.main.async {
          result(path.status == .satisfied)
        }
      }
      probe.start(queue: queue)
    }

    let connectivityEventChannel = FlutterEventChannel(
      name: "com.healthtribe.app/connectivity",
      binaryMessenger: messenger
    )
    connectivityEventChannel.setStreamHandler(ConnectivityStreamHandler())

    FlutterMethodChannel(
      name: "app.healthtribe/run_map",
      binaryMessenger: messenger
    ).setMethodCallHandler { call, result in
      guard call.method == "snapshot" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let latitude = args["latitude"] as? Double,
            let longitude = args["longitude"] as? Double,
            let meters = args["meters"] as? Double,
            CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)),
            meters.isFinite, meters > 0, meters <= 10000 else {
        result(FlutterError(code: "invalid_map_region", message: nil, details: nil))
        return
      }
      let options = MKMapSnapshotter.Options()
      options.region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
        latitudinalMeters: meters,
        longitudinalMeters: meters * 2
      )
      options.size = CGSize(width: 600, height: 300)
      options.scale = 1
      options.mapType = .mutedStandard
      options.showsPointsOfInterest = false
      options.showsBuildings = false
      let snapshotter = MKMapSnapshotter(options: options)
      snapshotter.start(with: DispatchQueue.main) { [snapshotter] image, _ in
        _ = snapshotter
        if let bytes = image?.image.pngData() {
          result(FlutterStandardTypedData(bytes: bytes))
        } else {
          result(nil)
        }
      }
    }

    privacyChannel = FlutterMethodChannel(
      name: "app.healthtribe/privacy",
      binaryMessenger: messenger
    )

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(screenshotTaken),
      name: UIApplication.userDidTakeScreenshotNotification,
      object: nil
    )
  }


  // Cover the UI before iOS captures the app-switcher snapshot.
  override func applicationWillResignActive(_ application: UIApplication) {
    guard privacyView == nil, let window = self.window else { return }
    let blur = UIBlurEffect(style: .systemMaterial)
    let view = UIVisualEffectView(effect: blur)
    view.frame = window.bounds
    view.tag = 9911
    window.addSubview(view)
    privacyView = view
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    privacyView?.removeFromSuperview()
    privacyView = nil
  }

  @objc private func screenshotTaken() {
    privacyChannel?.invokeMethod("screenshotTaken", arguments: nil)
  }

  private func readContacts(result: @escaping FlutterResult) {
    let authorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
    guard authorizationStatus == .authorized else {
      result([])
      return
    }

    let store = CNContactStore()
    let keys: [CNKeyDescriptor] = [
      CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
      CNContactPhoneNumbersKey as CNKeyDescriptor,
    ]
    let request = CNContactFetchRequest(keysToFetch: keys)
    var contacts = [[String: Any]]()

    do {
      try store.enumerateContacts(with: request) { contact, _ in
        let phones = contact.phoneNumbers
          .map { $0.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
        guard !phones.isEmpty else { return }

        let fullName = CNContactFormatter.string(from: contact, style: .fullName)?
          .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayName = fullName.isEmpty ? "Unknown Contact" : fullName

        contacts.append([
          "displayName": displayName,
          "phones": phones,
        ])
      }
      result(contacts)
    } catch {
      result(
        FlutterError(
          code: "contacts_error",
          message: "Unable to read contacts.",
          details: error.localizedDescription
        )
      )
    }
  }
}

private final class ConnectivityStreamHandler: NSObject, FlutterStreamHandler {
  private var monitor: NWPathMonitor?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    let pathMonitor = NWPathMonitor()
    monitor = pathMonitor
    pathMonitor.pathUpdateHandler = { path in
      DispatchQueue.main.async {
        events(path.status == .satisfied)
      }
    }
    pathMonitor.start(queue: DispatchQueue(label: "com.healthtribe.app.connectivity.stream"))
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    monitor?.cancel()
    monitor = nil
    return nil
  }
}
