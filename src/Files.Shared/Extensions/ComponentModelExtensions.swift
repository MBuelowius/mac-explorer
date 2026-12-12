// Copyright (c) Files Community
// Licensed under the MIT License.

// macOS: reflection over C# enum attributes -> descriptions declared by the enum's Swift conformance.
public enum ComponentModelExtensions {
    public static func getDescription<Value>(_ enumValue: Value) -> String {
        String(describing: enumValue)
    }

    public static func getValueFromDescription<Value: CaseIterable>(
        _ description: String,
        as type: Value.Type
    ) -> Value? {
        type.allCases.first { getDescription($0) == description }
    }
}
