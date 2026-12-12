// Copyright (c) Files Community
// Licensed under the MIT License.

import os

public enum SafetyExtensions {
    public static func ignoreExceptions(
        _ action: () throws -> Void,
        logger: Logger? = nil,
        exceptionToIgnore: (any Error.Type)? = nil
    ) throws -> Bool {
        let result: Void? = try ignoreExceptions(action, logger: logger, exceptionToIgnore: exceptionToIgnore)
        return result != nil
    }

    public static func ignoreExceptions(
        _ action: () async throws -> Void,
        logger: Logger? = nil,
        exceptionToIgnore: (any Error.Type)? = nil
    ) async throws -> Bool {
        let result: Void? = try await ignoreExceptions(action, logger: logger, exceptionToIgnore: exceptionToIgnore)
        return result != nil
    }

    public static func ignoreExceptions<Value>(
        _ action: () throws -> Value,
        logger: Logger? = nil,
        exceptionToIgnore: (any Error.Type)? = nil
    ) throws -> Value? {
        do {
            return try action()
        } catch {
            if let exceptionToIgnore, type(of: error) != exceptionToIgnore { throw error }
            logger?.info("\(LogPathHelper.sanitizeMessage(String(describing: error)), privacy: .private)")
            return nil
        }
    }

    public static func ignoreExceptions<Value>(
        _ action: () async throws -> Value,
        logger: Logger? = nil,
        exceptionToIgnore: (any Error.Type)? = nil
    ) async throws -> Value? {
        do {
            return try await action()
        } catch {
            if let exceptionToIgnore, type(of: error) != exceptionToIgnore { throw error }
            logger?.info("\(LogPathHelper.sanitizeMessage(String(describing: error)), privacy: .private)")
            return nil
        }
    }

    public static func wrap<Value>(
        _ input: @escaping () async throws -> Value,
        onFailed: (() async throws -> Value, any Error) async throws -> Value
    ) async throws -> Value {
        do {
            return try await input()
        } catch {
            return try await onFailed(input, error)
        }
    }

    public static func wrapAsync(
        _ input: @escaping () async throws -> Void,
        onFailed: (() async throws -> Void, any Error) async throws -> Void
    ) async throws {
        try await wrap(input, onFailed: onFailed)
    }
}
