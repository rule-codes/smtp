# smtp

A program hands a letter to a mail server.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €1,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/smtp", branch: "main")`
- `.product(name: "SMTP", package: "smtp")`
- `.product(name: "SMTP Test Support", package: "smtp")`

## Products

- `SMTP` (library)
- `SMTP Test Support` (library)

## Platforms

- macOS 27
- iOS 27
- tvOS 27
- watchOS 27
- visionOS 27

## Operations

### `SMTP.Client`

- `authenticate(_:)`
- `send(_:)`
- `quit()`
