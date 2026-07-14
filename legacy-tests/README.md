# Legacy tests — pre-engine-free relics (not compiled)

These test files were inherited from the streamlib monorepo snapshot but
predate the packages' conversion to the engine-free plugin SDK. They are
**not wired into any crate** and do not compile as written, for a
structural reason, not a missing-dependency reason:

Each of them registers the package processors **in-process** via
`PROCESSOR_REGISTRY.register::<streamlib_network::UdpSourceProcessor::Processor>()`
and then drives a `Runner` in the same process. That model only worked
when these packages compiled against the `streamlib` engine facade. As
engine-free packages, their processor types implement the plugin SDK's
traits — not the engine's — so in-process typed registration is
impossible by design (that is the capability split working as intended).

The correct rewrite is the **module-loading flow**: build/link the
package into a host's `streamlib_modules/` and let the runtime dlopen it
(`runtime.add_processor(processor_type_ref!(...))` with lazy module
discovery), the same shape as streamlib's `load_project_dylib_*`
integration tests. Until someone does that rewrite, the files are parked
here so the test logic (scenarios, assertions, fixtures) isn't lost:

| File | Original home | Pipeline exercised |
|---|---|---|
| `udp_loopback.rs` | packages/network | UdpSource → UdpSink loopback |
| `udp_burst_stress.rs` | packages/network | burst/overflow behavior |
| `udp_throughput_bench.rs` | packages/network | throughput measurement |
| `mavlink_over_udp.rs` | packages/mavlink | UdpSource → MavlinkDecoder → MavlinkEncoder → UdpSink round-trip |
| `udp_vadr_jpeg_e2e.rs` (+ `fixtures/`) | packages/vadr-vision | UDP chunks → depayloader → reassembly → JpegDecoder → frame counter (needs a GPU) |

The self-contained tests that survived the conversion still live in
their packages: `packages/network/tests/network_packet_serde_bytes_wire_format.rs`
and `packages/vadr-vision/tests/reassembly_integration.rs`.
