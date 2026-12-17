import FSKit
import Foundation
let c = FSClient.shared
let sem = DispatchSemaphore(value: 0)
c.fetchInstalledExtensions { mods, err in
  if let err { print("error: \(err)") }
  for m in mods ?? [] { print("module: \(m.bundleIdentifier) enabled=\(m.isEnabled) url=\(m.url.path)") }
  sem.signal()
}
sem.wait()
