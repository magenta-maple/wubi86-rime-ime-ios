import Foundation
import StoreKit

// 云同步账号买断。只在主 App 里购买，键盘扩展不发起内购。
@MainActor
enum AppleSyncPurchase {
    static let productID = "cn.kylebing.wubi86.sync.registration"

    struct Proof {
        let jws: String
        let transaction: Transaction

        // 账号开通成功后再结束交易。买断权益在结束后仍可恢复。
        func finish() async {
            await transaction.finish()
        }
    }

    enum PurchaseError: LocalizedError, Equatable {
        case productUnavailable
        case cancelled
        case pending
        case unverified
        case noEntitlement
        case revoked
        case unknown

        var errorDescription: String? {
            switch self {
            case .productUnavailable: return "App Store 没有返回该内购。请确认已填写显示名称、描述和价格，并且中国区可售"
            case .cancelled: return "已取消购买"
            case .pending: return "购买待处理。通过后请点「恢复购买」完成注册"
            case .unverified: return "Apple 未能验证这笔购买"
            case .noEntitlement: return "没有找到可恢复的购买"
            case .revoked: return "该购买已退款，无法开通账号"
            case .unknown: return "购买未完成"
            }
        }
    }

    // 读取 App Store 上的展示价格，失败时返回空字符串。
    static func displayPrice() async -> String {
        (try? await loadProduct())?.displayPrice ?? ""
    }

    // 当前 Apple 账号是否已拥有这笔买断（含本地 StoreKit / 沙盒已购）。
    static func hasEntitlement() async -> Bool {
        guard let result = await Transaction.latest(for: productID) else { return false }
        guard let transaction = try? checkVerified(result) else { return false }
        return transaction.revocationDate == nil && transaction.productID == productID
    }

    // 发起买断。返回 Apple 签名的交易，供服务端验单后开通账号。
    static func purchase() async throws -> Proof {
        let product = try await loadProduct()
        let result: Product.PurchaseResult
        do {
            result = try await product.purchase()
        } catch {
            throw mapStoreError(error)
        }
        return try proof(from: result)
    }

    // 向 Apple 同步后取出这笔买断的现有交易。
    static func restore() async throws -> Proof {
        do {
            try await AppStore.sync()
        } catch {
            throw mapStoreError(error)
        }
        guard let result = await Transaction.latest(for: productID) else {
            throw PurchaseError.noEntitlement
        }
        let transaction = try checkVerified(result)
        if transaction.revocationDate != nil {
            throw PurchaseError.revoked
        }
        guard transaction.productID == productID else {
            throw PurchaseError.noEntitlement
        }
        return Proof(jws: result.jwsRepresentation, transaction: transaction)
    }

    // 商品刚建好时第一次查询经常是空的，隔一秒再问几次。
    private static func loadProduct() async throws -> Product {
        var lastError: Error?
        for attempt in 0..<3 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            do {
                if let product = try await Product.products(for: [productID]).first {
                    return product
                }
            } catch {
                lastError = error
            }
        }
        if let lastError {
            throw lastError
        }
        throw PurchaseError.productUnavailable
    }

    private static func proof(from result: Product.PurchaseResult) throws -> Proof {
        switch result {
        case .success(let verification):
            let transaction = try checkVerified(verification)
            if transaction.revocationDate != nil {
                throw PurchaseError.revoked
            }
            return Proof(jws: verification.jwsRepresentation, transaction: transaction)
        case .userCancelled:
            throw PurchaseError.cancelled
        case .pending:
            throw PurchaseError.pending
        @unknown default:
            throw PurchaseError.unknown
        }
    }

    private static func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified:
            throw PurchaseError.unverified
        case .verified(let value):
            return value
        }
    }

    private static func mapStoreError(_ error: Error) -> Error {
        if let sk = error as? StoreKitError, case .userCancelled = sk {
            return PurchaseError.cancelled
        }
        return error
    }
}
