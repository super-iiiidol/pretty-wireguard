import Foundation

final class Check: NSObject, NSXPCListenerDelegate, WGBarControl {
  func listener(_ l: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
    guard c.effectiveUserIdentifier == getuid() else { return false }
    c.exportedInterface = NSXPCInterface(with: WGBarControl.self)
    c.exportedObject = self
    c.resume()
    return true
  }
  func perform(
    _ action: String, name: String, configuration: String, reply: @escaping (String) -> Void
  ) { reply("ready") }
}
let server = Check()
let code = try Bridge.codeHash()
let invalid = String(repeating: "0", count: 40)
func check(_ client: String, _ service: String, _ expected: Bool) throws {
  let listener = NSXPCListener.anonymous()
  listener.delegate = server
  listener.setConnectionCodeSigningRequirement(try Bridge.requirement(client))
  listener.resume()
  let c = NSXPCConnection(listenerEndpoint: listener.endpoint)
  c.setCodeSigningRequirement(try Bridge.requirement(service))
  c.remoteObjectInterface = NSXPCInterface(with: WGBarControl.self)
  c.resume()
  defer {
    c.invalidate()
    listener.invalidate()
  }
  let complete = DispatchSemaphore(value: 0)
  let proxy =
    c.remoteObjectProxyWithErrorHandler { _ in
      if expected { exit(3) }
      complete.signal()
    } as! WGBarControl
  proxy.perform("ping", name: "", configuration: "") { s in
    if !expected || s != "ready" { exit(4) }
    complete.signal()
  }
  if complete.wait(timeout: .now() + 3) != .success { exit(5) }
}
try check(code, code, true)
try check(invalid, code, false)
try check(code, invalid, false)
print("PASS XPC matching identity, rejected client, rejected server")
