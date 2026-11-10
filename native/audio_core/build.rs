fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        // Registry access used by ASIO. COM is initialized on the audio thread.
        println!("cargo:rustc-link-lib=advapi32");
    }
}
