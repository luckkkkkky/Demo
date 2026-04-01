import Foundation

protocol ThenCompatible {}

extension ThenCompatible where Self: AnyObject {
    @discardableResult
    func then(_ configure: (Self) -> Void) -> Self {
        configure(self)
        return self
    }
}

extension NSObject: ThenCompatible {}
