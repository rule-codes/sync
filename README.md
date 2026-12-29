# sync

Use this package when records live in a local store on several devices and must end the same on each, over a sync service you can replace.

Class: composition.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €2,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/sync", branch: "main")`
- `.product(name: "Sync", package: "sync")`
- `.product(name: "Sync SQLite", package: "sync")`, which needs `traits: ["SQLite"]` on the `.package` line
- `.product(name: "Sync Test Support", package: "sync")`

Module `Either` here has the same name as the one of pointfreeco/swift-prelude; to use both, write:

`.product(name: "Either", package: "swift-prelude", moduleAliases: ["Either": "PointFreeEither"])`

Module `Path` here has the same name as the one of mxcl/path.swift; to use both, write:

`.product(name: "Path", package: "path.swift", moduleAliases: ["Path": "MXPath"])`

Module `Path` here has the same name as the one of mxcl/swift-sh, and no alias is known to build both into one app.

Module `Tagged` here has the same name as the one of pointfreeco/swift-tagged; to use both, write:

`.product(name: "Tagged", package: "swift-tagged", moduleAliases: ["Tagged": "PointFreeTagged"])`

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

## Interface

### Sync

- `Sync` (enum)
- `Sync.Access` (enum)
- `Sync.Account` (enum)
- `Sync.Account.Rows` (enum)
- `Sync.Archive` (struct)
- `Sync.Archive.Interface` (protocol)
- `Sync.Asset` (struct)
- `Sync.Asset.Content` (enum)
- `Sync.Batch` (struct)
- `Sync.Binding` (struct)
- `Sync.Binding.Bound` (struct)
- `Sync.Binding.Interface` (protocol)
- `Sync.Change` (enum)
- `Sync.Exchange` (struct)
- `Sync.Exchange.Interface` (protocol)
- `Sync.Field` (struct)
- `Sync.Field.Key` (typealias)
- `Sync.Invitation` (struct)
- `Sync.Outcome` (struct)
- `Sync.Outcome.Answer` (enum)
- `Sync.Outcome.Refusal` (enum)
- `Sync.Owner` (enum)
- `Sync.Pending` (struct)
- `Sync.Position` (struct)
- `Sync.Record` (struct)
- `Sync.Record.ID` (struct)
- `Sync.Record.Kind` (typealias)
- `Sync.Record.Name` (typealias)
- `Sync.Record.Place` (struct)
- `Sync.Record.Version` (struct)
- `Sync.Rules` (struct)
- `Sync.Rules.Cycle` (struct)
- `Sync.Session` (struct)
- `Sync.Session.Failure` (enum)
- `Sync.Session.Interface` (protocol)
- `Sync.Session.Keeper` (class)
- `Sync.Session.Move` (enum)
- `Sync.Session.State` (enum)
- `Sync.Share` (struct)
- `Sync.Sharing` (struct)
- `Sync.Sharing.Interface` (protocol)
- `Sync.Sharing.Refusal` (enum)
- `Sync.Store` (struct)
- `Sync.Store.Interface` (protocol)
- `Sync.Unavailable` (struct)
- `Sync.User` (struct)
- `Sync.Value` (enum)
- `Sync.Zone` (struct)
- `Sync.Zone.Loss` (enum)

### Sync_SQLite

- `Sync.Database` (struct)
- `Sync.Database.Abort` (enum)
- `Sync.Database.Applying` (struct)
- `Sync.Database.Applying.Input` (typealias)
- `Sync.Database.Applying.Output` (typealias)
- `Sync.Database.Error` (enum)
- `Sync.Database.Inheritance` (struct)
- `Sync.Database.Metadata` (struct)
- `Sync.Identifier` (protocol)

### Sync_Test_Support

- `Sync.Denial` (enum)
- `Sync.Device` (struct)
- `Sync.Edit` (enum)
- `Sync.Laws` (enum)
- `Sync.Laws.Law` (enum)
- `Sync.Laws.Subject` (struct)
- `Sync.Laws.Violation` (struct)
- `Sync.Memory` (class)
- `Sync.Replica` (struct)
- `Sync.Service` (class)

## Operations

### `Sync.Archive`

- `record(_:assets:under:)`
- `share(_:of:)`
- `position(_:)`
- `zone(_:owner:)`

### `Sync.Binding`

- `current()`
- `bind(_:)`
- `rebind(_:)`
- `join()`

### `Sync.Exchange`

- `user()`
- `begin(_:)`
- `settle()`
- `forget()`

### `Sync.Session`

- `start()`
- `follow()`
- `current()`
- `reason()`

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
