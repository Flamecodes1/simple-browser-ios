import Foundation

/// Simple Sync server (Supabase project "simple-upload"). The publishable key is meant to
/// be public: the sync tables are locked, only the token-checked sync_* functions are open.
enum SyncConfig {
    static let url = URL(string: "https://ozymknnifygapenwnnxd.supabase.co")!
    static let publishableKey = "sb_publishable_GYPZVadDezaPkOn8gkdZjQ_aAvnQgxD"
}
