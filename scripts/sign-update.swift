#!/usr/bin/env swift
import Foundation
import CryptoKit
import Darwin

// The release machine owns this key. Only its public half belongs in the app.
let directory = URL.applicationSupportDirectory.appendingPathComponent("dotChat Release Signing", isDirectory: true)
let file = directory.appendingPathComponent("ed25519.key")
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
do {
    if CommandLine.arguments.dropFirst().first == "--initialize" {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let key = Curve25519.Signing.PrivateKey()
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { fail("Refusing to overwrite an existing signing key.") }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try output.write(contentsOf: key.rawRepresentation)
        try output.close()
        print(key.publicKey.rawRepresentation.base64EncodedString())
        exit(0)
    }
    guard CommandLine.arguments.count == 3 else { fail("Usage: sign-update.swift ARCHIVE PUBLIC-KEY-FILE") }
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: file))
    let trusted = try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard key.publicKey.rawRepresentation.base64EncodedString() == trusted else {
        fail("The release key does not match the app's public key.")
    }
    let archive = URL(fileURLWithPath: CommandLine.arguments[1])
    let bytes = try Data(contentsOf: archive)
    let signature = try key.signature(for: bytes)
    guard key.publicKey.isValidSignature(signature, for: bytes) else { fail("Signature verification failed.") }
    try signature.write(to: archive.appendingPathExtension("sig"), options: .atomic)
} catch { fail(error.localizedDescription) }
