// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class Ioc {
    // macOS: CommunityToolkit's default service provider -> a Swift registry keyed by protocol metatype.
    static let `default` = Ioc()

    private var services: [ObjectIdentifier: Any] = [:]

    func register<Service>(_ type: Service.Type, _ instance: Service) {
        let key = ObjectIdentifier(type)
        precondition(services[key] == nil, "Service already registered: \(type)")
        services[key] = instance
    }

    func getRequiredService<Service>(_ type: Service.Type) -> Service {
        guard let service = services[ObjectIdentifier(type)] as? Service else {
            preconditionFailure("Service not registered: \(type)")
        }
        return service
    }
}
