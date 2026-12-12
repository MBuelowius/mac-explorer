// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class Ioc {
    // macOS: CommunityToolkit's default service provider -> a Swift registry keyed by protocol metatype.
    static let `default` = Ioc()

    private var services: [ObjectIdentifier: Any] = [:]
    private var factories: [ObjectIdentifier: @MainActor () -> Any] = [:]

    func register<Service>(_ type: Service.Type, _ instance: Service) {
        let key = ObjectIdentifier(type)
        precondition(services[key] == nil && factories[key] == nil, "Service already registered: \(type)")
        services[key] = instance
    }

    func register<Service>(_ type: Service.Type, factory: @escaping @MainActor () -> Service) {
        let key = ObjectIdentifier(type)
        precondition(services[key] == nil && factories[key] == nil, "Service already registered: \(type)")
        factories[key] = factory
    }

    func getService<Service>(_ type: Service.Type) -> Service? {
        let key = ObjectIdentifier(type)
        if let factory = factories.removeValue(forKey: key) { services[key] = factory() }
        return services[key] as? Service
    }

    func isServiceRegistered<Service>(_ type: Service.Type) -> Bool {
        let key = ObjectIdentifier(type)
        return services[key] != nil || factories[key] != nil
    }

    func getCommandService<Service>(_ type: Service.Type) throws -> Service {
        guard let service = getService(type) else {
            throw CommandServiceUnavailable(service: String(describing: type))
        }
        return service
    }

    func getRequiredService<Service>(_ type: Service.Type) -> Service {
        guard let service = getService(type) else {
            preconditionFailure("Service not registered: \(type)")
        }
        return service
    }
}
