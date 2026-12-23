# sync

Use this package when records live in a local store on several devices and must end the same on each, over a sync service you can replace.

Class: composition.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €1,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/sync", branch: "main")`
- `.product(name: "Sync", package: "sync")`
- `.product(name: "Sync SQLite", package: "sync")`
- `.product(name: "Sync Test Support", package: "sync")`

## Products

- `Sync` (library)
- `Sync SQLite` (library)
- `Sync Test Support` (library)

## Traits

- `SQLite`

## Platforms

- macOS 27
- iOS 27
- tvOS 27
- watchOS 27
- visionOS 27

## Operations

### `Sync.Sharing`

- `share(_:access:)`
- `accept(_:)`
- `end(_:)`

### `Sync.Store`

- `changes(limit:)`
- `apply(_:)`
- `settle(_:)`
- `account(_:)`
- `position()`

## Laws

- `Sync.Laws.violation(_:on:)`
