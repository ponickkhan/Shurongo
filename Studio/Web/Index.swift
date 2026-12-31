import Foundation
import JavaScriptCore
// This context has no native callbacks, filesystem, network or module loader.
guard let context=JSContext(),
      let source=try? String(contentsOf:URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/studio-web.js"),encoding:.utf8),
      let input=String(data:FileHandle.standardInput.readDataToEndOfFile(),encoding:.utf8) else{exit(2)}
context.exceptionHandler = { _, error in
    FileHandle.standardError.write(Data((error?.toString() ?? "Parser failed").utf8))
}
context.evaluateScript(source)
guard let result=context.objectForKeyedSubscript("StudioIndex")?.invokeMethod("scan",withArguments:[input]),result.isString,let json=result.toString() else{exit(1)}
FileHandle.standardOutput.write(Data(json.utf8))
