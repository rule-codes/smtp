# smtp

A program hands a letter to a mail server.

Class: composition.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €2,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/smtp", branch: "main")`
- `.product(name: "SMTP", package: "smtp")`
- `.product(name: "SMTP Test Support", package: "smtp")`

Module `Async` here has the same name as the one of vapor/core; to use both, write:

`.product(name: "Async", package: "core", moduleAliases: ["Async": "VaporAsync"])`

Module `Either` here has the same name as the one of pointfreeco/swift-prelude; to use both, write:

`.product(name: "Either", package: "swift-prelude", moduleAliases: ["Either": "PointFreeEither"])`

Module `Path` here has the same name as the one of mxcl/path.swift; to use both, write:

`.product(name: "Path", package: "path.swift", moduleAliases: ["Path": "MXPath"])`

Module `Path` here has the same name as the one of mxcl/swift-sh, and no alias is known to build both into one app.

Module `Storage` here has the same name as the one of supabase/supabase-swift; to use both, write:

`.product(name: "Storage", package: "supabase-swift", moduleAliases: ["Storage": "SupabaseStorage"])`

Module `Tagged` here has the same name as the one of pointfreeco/swift-tagged; to use both, write:

`.product(name: "Tagged", package: "swift-tagged", moduleAliases: ["Tagged": "PointFreeTagged"])`

Module `XML` here has the same name as the one of apple/swift-mmio, and no alias is known to build both into one app.

## Products

- `SMTP` (library)
- `SMTP Test Support` (library)

## Platforms

- macOS 27
- iOS 27
- tvOS 27
- watchOS 27
- visionOS 27

## Interface

### SMTP

- `SMTP` (enum)
- `SMTP.Client` (struct)
- `SMTP.Client.Interface` (protocol)
- `SMTP.Content` (struct)
- `SMTP.Content.Unreadable` (struct)
- `SMTP.Credential` (enum)
- `SMTP.Error` (enum)
- `SMTP.Exposure` (enum)
- `SMTP.Letter` (struct)
- `SMTP.Loss` (enum)
- `SMTP.Mechanism` (enum)
- `SMTP.Receipt` (struct)
- `SMTP.Recipient` (struct)
- `SMTP.Retry` (enum)
- `SMTP.Security` (enum)
- `SMTP.Step` (enum)
- `SMTP.Token` (struct)

### SMTP_Test_Support

- `SMTP.Server` (struct)
- `SMTP.Server.Fault` (enum)
- `SMTP.Server.Received` (struct)
- `SMTP.Server.Visit` (struct)

## Operations

### `SMTP.Client`

- `authenticate(_:)`
- `send(_:)`
- `quit()`
