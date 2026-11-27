import Foundation

// Foundation helpers live here (not in files that import Testing): the local
// Command Line Tools toolchain lacks the Testing/Foundation cross-import overlay,
// so a test file importing both fails to compile there.

func testURL(_ string: String) -> URL { URL(string: string)! }
func testDirectory(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }
func utf8Data(_ string: String) -> Data { Data(string.utf8) }
func utf8String(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }
