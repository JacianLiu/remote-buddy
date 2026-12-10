import Foundation

/// Flushes all work currently enqueued on `queue` synchronously.
func flushDispatchQueue(_ queue: DispatchQueue) {
    queue.sync {}
}

/// Waits for all work currently enqueued on `queue` to finish, then hops back to the main queue.
func flushDispatchQueueToMain(_ queue: DispatchQueue) async {
    await withCheckedContinuation { continuation in
        queue.async {
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }
}
