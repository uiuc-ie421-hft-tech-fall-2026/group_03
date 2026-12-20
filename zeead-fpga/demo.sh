#!/usr/bin/env bash
set -euo pipefail

banked=0
if [[ ${1:-} == banked ]]; then
    banked=1
    shift
fi
mode=${1:-demo}
if [[ $# -gt 2 || ( $mode != chatbot && $# -gt 1 ) ||
      ( $mode != probe && $mode != demo && $mode != bench && $mode != chatbot ) ]]; then
    echo 'Usage: bash demo.sh [banked] [probe|demo|bench] or bash demo.sh chatbot [max-output-tokens]' >&2
    exit 2
fi
if [[ $mode == chatbot ]]; then
    banked=1
    chat_limit=${2-32}
    if [[ ! $chat_limit =~ ^[1-9][0-9]{0,3}$ ]] || (( chat_limit > 4096 )); then
        echo 'The chatbot output limit must be a whole number from 1 to 4096.' >&2
        exit 2
    fi
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
xrt_dir=${XILINX_XRT:-/opt/xilinx/xrt}
bdf=0000:83:00.1
model=${BITNET_MODEL:-build/model/model.bin}
build_dir=build/hft03-demo
image_sha=739aed98e68625b7d7804daadb620f938f94e4b3117437bfeec2853d90bd9a12
image_url=https://raw.githubusercontent.com/kyleStadler1/fpga_transformer/364532ad731bf445949e5a9c017978328342b9e8/artifacts/u55c/bitnet.xclbin
image=artifacts/u55c/bitnet.xclbin
banked_dir=build/model/banked16
banked_artifacts=artifacts/u55c-banked16
if [[ $banked == 1 && -n ${BITNET_XCLBIN:-} ]]; then
    # A locally linked image (boards/u55c/vitis/link_banked.sh) instead of the pinned one.
    image=$(realpath -e "$BITNET_XCLBIN")
    echo "Using $image, sha256 $(sha256sum "$image" | cut -d' ' -f1)"
elif [[ $banked == 1 ]]; then
    image=$banked_artifacts/bitnet_u55c.xclbin
    (cd "$banked_artifacts" && sha256sum -c bitnet_u55c.xclbin.sha256)
elif [[ ! -f $image ]]; then
    image=$build_dir/bitnet-$image_sha.xclbin
fi

check_sha256() {
    printf '%s  %s\n' "$1" "$2" | sha256sum -c
}

if [[ $mode != probe ]]; then
    if [[ $banked == 1 ]]; then
        bash prepare-model.sh banked
    else
        check_sha256 757310a0169c55a4c42ab3ba96cb7a098cb6be8e4afc6df25d92c39057a6008e "$model"
    fi
fi

interface_file=/sys/bus/pci/devices/$bdf/interface_uuids
if [[ ! -r $interface_file ]] || ! grep -Fxiq b7ac1abe1e3e1cb686d5a81232452676 "$interface_file"; then
    echo "Expected U55C shell interface was not found on $bdf." >&2
    exit 1
fi

if ! command -v g++ >/dev/null; then
    echo 'The native XRT demo needs g++ on this host.' >&2
    exit 1
fi

mkdir -p -- "$build_dir"
export LD_LIBRARY_PATH="$xrt_dir/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
run_dir=$(mktemp -d "$build_dir/run.XXXXXX")
trap 'rm -f -- "$run_dir/demo" "$run_dir/transport" "$run_dir/bitnet.xclbin"; rmdir -- "$run_dir"' EXIT

if [[ $banked == 0 ]]; then
    if [[ ! -f $image ]]; then
        curl -fL "$image_url" -o "$run_dir/bitnet.xclbin"
        check_sha256 "$image_sha" "$run_dir/bitnet.xclbin"
        mv -- "$run_dir/bitnet.xclbin" "$image"
    fi
    check_sha256 "$image_sha" "$image"
fi

g++ -std=c++17 -O2 -Wall -Wextra -isystem "$xrt_dir/include" -L "$xrt_dir/lib" \
    -x c++ - -o "$run_dir/demo" -lxrt_coreutil -pthread <<'CPP'
#include <xrt/experimental/xrt_ip.h>
#include <xrt/experimental/xrt_xclbin.h>
#include <xrt/xrt_bo.h>
#include <xrt/xrt_device.h>

#include <algorithm>
#include <chrono>
#include <csignal>
#include <cstdint>
#include <cstring>
#include <exception>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace {
using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;

constexpr int hbm_group = 39;
constexpr std::size_t model_bytes = 1076318208;
constexpr std::size_t arena_bytes = 1407668224;
constexpr std::size_t chunk_bytes = 8 * 1024 * 1024;
constexpr std::size_t bank_bytes = 512 * 1024 * 1024;
constexpr std::size_t weight_image_bytes = 68079616;
constexpr uint32_t first_weight_bank = 3, lanes = 16;

// Byte offsets relative to the user-managed compute unit.
constexpr uint32_t command = 0x800, status = 0x804, append = 0x808;
constexpr uint32_t output = 0x80c, limit = 0x810, append_position = 0x814;
constexpr uint32_t process_position = 0x818, count = 0x820, cycles = 0x824;
constexpr uint32_t reason = 0x828, ack = 0x82c, kv_prefix = 0x830;
constexpr uint32_t busy = 1, done = 2, output_valid = 8, fault_mask = 0xf4;
constexpr uint32_t vocabulary_size = 128256, context_size = 4096;
volatile std::sig_atomic_t interrupted = 0;

void interrupt_chatbot(int)
{
    interrupted = 1;
}

void require(bool condition, const char* message)
{
    if (!condition)
        throw std::runtime_error(message);
}

void probe(xrt::ip& ip, bool banked, std::ostream& log)
{
    const auto id = ip.read_register(0x000);
    const auto version = ip.read_register(0x004);
    const auto clock_hz = ip.read_register(0x00c);
    const auto abi = ip.read_register(0x024);
    const auto before = ip.read_register(0x020);
    std::this_thread::sleep_for(1ms);
    const auto after = ip.read_register(0x020);
    const auto state = ip.read_register(status);

    log << "ID=0x" << std::hex << id << " status=0x" << state << std::dec
              << " version=" << version << (banked ? " rtl_nominal_clock_hz=" : " clock_hz=") << clock_hz << " ABI=" << abi
              << " ticks=" << before << " -> " << after << std::endl;
    // clock_hz is the RTL's nominal kernel clock (memory.json): 200 MHz pinned image, 225 MHz now.
    require(id == 0x424e5431 && version == 1 && (clock_hz == 200000000 || clock_hz == 225000000) && abi == 2,
            "Unexpected BitNet register values");
    require(before != after && !(state & (busy | fault_mask | output_valid)),
            "Kernel clock stalled, or generation is busy, faulted, or has pending output");
    if (banked) {
        require(ip.read_register(0x900) == 0x42575031 && ip.read_register(0x90c) == lanes + 2,
                "Expected 16 lanes and two shared-memory interfaces");
        log << "BitNet memory interfaces: " << lanes + 2 << std::endl;
    }
    log << "PROBE PASS" << std::endl;
}

void upload_and_verify(xrt::bo& buffer, std::ifstream& file, std::size_t file_offset,
                       std::size_t bytes, std::size_t capacity, uint64_t address)
{
    if (buffer.address() != address) {
        std::cerr << "HBM buffer base: 0x" << std::hex << buffer.address()
                  << " expected: 0x" << address << std::dec << '\n';
        throw std::runtime_error("BitNet HBM buffer has the wrong device address");
    }

    auto* mapped = buffer.map<char*>();
    file.seekg(file_offset);
    require(static_cast<bool>(file.read(mapped, bytes)), "Could not read packed model bytes");
    std::memset(mapped + bytes, 0, capacity - bytes);
    for (std::size_t offset = 0; offset < capacity; offset += chunk_bytes) {
        const auto size = std::min(chunk_bytes, capacity - offset);
        buffer.sync(XCL_BO_SYNC_BO_TO_DEVICE, size, offset);
    }

    // Erase each host-side chunk before reading HBM back to detect a no-op transfer.
    file.seekg(file_offset);
    std::vector<char> expected(chunk_bytes);
    for (std::size_t offset = 0; offset < bytes; offset += chunk_bytes) {
        const auto size = std::min(chunk_bytes, bytes - offset);
        require(static_cast<bool>(file.read(expected.data(), size)), "Could not reread packed model bytes");
        for (std::size_t i = 0; i < size; ++i)
            mapped[offset + i] = static_cast<char>(~static_cast<unsigned char>(expected[i]));
        buffer.sync(XCL_BO_SYNC_BO_FROM_DEVICE, size, offset);
        if (std::memcmp(mapped + offset, expected.data(), size) != 0) {
            std::cerr << "HBM readback mismatch at device address 0x" << std::hex << address + offset
                      << std::dec << '\n';
            throw std::runtime_error("Model upload verification failed");
        }
    }
}

std::vector<int> banked_indices(const xrt::xclbin& image)
{
    const auto memories = image.get_mems();
    std::vector<int> indices;
    for (uint32_t bank = 0; bank < first_weight_bank + lanes; ++bank) {
        const auto tag = "HBM[" + std::to_string(bank) + ']';
        const auto entry = std::find_if(memories.begin(), memories.end(), [&](const auto& memory) {
            return memory.get_tag() == tag && memory.get_used() &&
                   memory.get_base_address() == bank * bank_bytes && memory.get_size_kb() * 1024 == bank_bytes;
        });
        if (entry == memories.end())
            throw std::runtime_error("Expected an individual memory aperture for " + tag);
        indices.push_back(entry->get_index());
    }
    return indices;
}

std::vector<xrt::bo> load_banked(xrt::device& device, std::ifstream& model, const std::vector<int>& indices,
                                 const std::string& channel_dir)
{
    std::vector<xrt::bo> buffers;
    buffers.reserve(indices.size());
    for (uint32_t bank = 0; bank < first_weight_bank; ++bank) {
        const auto address = bank * bank_bytes;
        const auto capacity = std::min(bank_bytes, arena_bytes - address);
        buffers.emplace_back(device, capacity, xrt::bo::flags::normal, indices[bank]);
        upload_and_verify(buffers.back(), model, address, std::min(capacity, model_bytes - address),
                          capacity, address);
    }
    for (uint32_t lane = 0; lane < lanes; ++lane) {
        const auto filename = channel_dir + "/channel" + (lane < 10 ? "0" : "") + std::to_string(lane) + ".bin";
        std::ifstream weights(filename, std::ios::binary | std::ios::ate);
        require(weights && weights.tellg() == static_cast<std::streamoff>(weight_image_bytes),
                "Unexpected channel weight image size");
        const auto bank = first_weight_bank + lane;
        buffers.emplace_back(device, weight_image_bytes, xrt::bo::flags::normal, indices[bank]);
        upload_and_verify(buffers.back(), weights, 0, weight_image_bytes, weight_image_bytes, bank * bank_bytes);
    }
    return buffers;
}

struct Completion {
    uint32_t state = 0;
    std::vector<uint32_t> tokens;
    double first_token_seconds = 0;
};

Completion wait_for_completion(xrt::ip& ip, std::size_t expected_count, bool interactive = false,
                               Clock::time_point start = Clock::now())
{
    Completion result;
    auto deadline = Clock::now() + 30s;
    auto last_position = interactive ? ip.read_register(process_position) : 0;
    bool exceeded_deadline = false;
    std::size_t seen = 0;
    for (;;) {
        result.state = ip.read_register(status);
        if (result.state & output_valid) {
            const auto token = ip.read_register(output);
            if (++seen <= expected_count) {
                if (seen == 1)
                    result.first_token_seconds = std::chrono::duration<double>(Clock::now() - start).count();
                result.tokens.push_back(token);
                if (interactive)
                    std::cout << "{\"event\":\"token\",\"id\":" << token << '}' << std::endl;
                else
                    std::cout << "FPGA token: " << token << std::endl;
            }
        } else if (!(result.state & busy) && (result.state & (done | fault_mask))) {
            require(seen <= expected_count, "FPGA emitted more output than requested");
            require(!exceeded_deadline, "Generation completed after the 30 s deadline");
            return result;
        } else {
            require(!exceeded_deadline || (result.state & busy),
                    "FPGA became idle without reporting completion");
            std::this_thread::sleep_for(1ms);
        }

        if (!exceeded_deadline && Clock::now() >= deadline) {
            require(result.state & busy, "No generation completion after 30 s");
            if (interactive) {
                const auto position = ip.read_register(process_position);
                if (position != last_position) {
                    last_position = position;
                    deadline = Clock::now() + 30s;
                    continue;
                }
            }
            exceeded_deadline = true;
            std::cerr << "FPGA still busy at the deadline. Keeping HBM allocated until idle. "
                         "Leave the process running and notify the lab operator.\n";
        }
    }
}

void clear_context(xrt::ip& ip)
{
    require(!(ip.read_register(status) & (busy | output_valid)), "Context is in use");
    ip.write_register(ack, 1);
    ip.write_register(command, 3);
    const auto result = wait_for_completion(ip, 0);
    if (result.state != done) {
        std::cerr << "Clear status=0x" << std::hex << result.state << std::dec
                  << " reason=" << ip.read_register(reason) << '\n';
        throw std::runtime_error("Context clear failed");
    }
    require(ip.read_register(append_position) == 0 && ip.read_register(process_position) == 0 &&
            ip.read_register(kv_prefix) == 0 && ip.read_register(count) == 0,
            "Context positions did not clear");
    ip.write_register(ack, 1);
}

void report_hidden(xrt::bo& buffer, const char* label, std::size_t hbm_offset)
{
    constexpr std::size_t hidden_bytes = 2560 * sizeof(uint16_t);
    const auto* mapped = buffer.map<unsigned char*>() + hbm_offset;
    buffer.sync(XCL_BO_SYNC_BO_FROM_DEVICE, hidden_bytes, hbm_offset);

    uint64_t fingerprint = 14695981039346656037ULL; // FNV-1a over the raw bytes.
    std::size_t nonzero = 0;
    for (std::size_t i = 0; i < hidden_bytes; i += 2) {
        nonzero += (mapped[i] != 0 || (mapped[i + 1] & 0x7f) != 0);
        fingerprint = (fingerprint ^ mapped[i]) * 1099511628211ULL;
        fingerprint = (fingerprint ^ mapped[i + 1]) * 1099511628211ULL;
    }

    std::cout << label << " nonzero=" << nonzero << " fnv1a64=0x" << std::hex << fingerprint
              << " first_bf16=";
    for (std::size_t i = 0; i < 16; i += 2)
        std::cout << ' ' << (mapped[i] | (static_cast<unsigned>(mapped[i + 1]) << 8));
    std::cout << std::dec << std::endl;
}

void report_inference_mismatch(xrt::ip& ip, xrt::bo& buffer, bool banked)
{
    const auto decoder_progress = ip.read_register(0x0614);
    std::cout << "decoder layers=" << ((decoder_progress >> 8) & 0x3f)
              << " stage=" << (decoder_progress & 0x3f) << " cycles=" << ip.read_register(0x0610)
              << " child_errors=0x" << std::hex << ip.read_register(0x061c) << std::dec << std::endl;
    std::cout << "head token=" << ip.read_register(0x0724)
              << " logit=0x" << std::hex << ip.read_register(0x0728) << std::dec
              << " rows=" << ip.read_register(0x0734) << " cycles=" << ip.read_register(0x0720)
              << " read_beats=" << ip.read_register(0x072c) << std::endl;

    // Decoder ping, pong and result at SCRATCH_OFFSET + 0x40000/0x42000/0x44000.
    const std::size_t scratch_offset = 0x52e75000 - (banked ? 2 * bank_bytes : 0);
    report_hidden(buffer, "decoder ping", scratch_offset + 0x40000);
    report_hidden(buffer, "decoder pong", scratch_offset + 0x42000);
    report_hidden(buffer, "final norm", scratch_offset + 0x44000);
}

void report_banked_reads(xrt::ip& ip, double seconds)
{
    const auto window = ip.read_register(0x904);
    const auto flags = ip.read_register(0x908);
    if (!window || flags) {
        std::cout << "HBM read counters unavailable, flags=" << flags << std::endl;
        return;
    }
    // Per-channel block: 0x0a00 + 0x20*port, ports 0-15 the lanes, 16 vec, 17 attn.
    // 0x0920 + 0x20*port is the KV260 block and only aliases ports 0-3.
    // +0 read beats, +8 cycles a beat waited on the engine (rvalid && !rready),
    // +0xc cycles a read was outstanding with no beat (memory).
    uint64_t beats = 0, held = 0, waited = 0;
    unsigned active = 0;
    std::cout << "Weight-lane accepted read beats:";
    for (uint32_t lane = 0; lane < lanes; ++lane) {
        const uint32_t base = 0x0a00 + 0x20 * lane;
        const auto reads = ip.read_register(base);
        active += reads != 0;
        beats += reads;
        held += ip.read_register(base + 0x8);
        waited += ip.read_register(base + 0xc);
        std::cout << ' ' << reads;
    }
    const auto gb_per_second = beats * 16.0 / seconds / 1e9;
    std::cout << " | active " << active << '/' << lanes << " | " << gb_per_second
              << " GB/s on lane AXI ports" << std::endl;
    std::cout << "Lane cycles over " << window << ": beats " << beats << " held-by-engine " << held
              << " waiting-on-memory " << waited << " (sums over 16 lanes)" << std::endl;
}

struct Generation {
    std::vector<uint32_t> tokens;
    double seconds;
};

Generation generate_tokens(xrt::ip& ip, const std::vector<uint32_t>& prompt, uint32_t max_tokens,
                           bool interactive = false)
{
    const auto prompt_end = ip.read_register(append_position) + prompt.size();
    for (const auto token : prompt)
        ip.write_register(append, token);
    require(ip.read_register(append_position) == prompt_end, "Prompt append failed");
    ip.write_register(limit, max_tokens);
    const auto start = Clock::now();
    ip.write_register(command, 1);

    auto result = wait_for_completion(ip, max_tokens, interactive, start);
    const auto stop = ip.read_register(reason);
    const auto generated = ip.read_register(count);
    const auto appended = ip.read_register(append_position);
    const auto processed = ip.read_register(process_position);
    const auto prefix = ip.read_register(kv_prefix);
    const auto cycle_count = ip.read_register(cycles);
    const auto seconds = std::chrono::duration<double>(Clock::now() - start).count();
    auto& log = interactive ? std::cerr : std::cout;
    if (!interactive || result.state != (0x100 | done))
        log << "status=0x" << std::hex << result.state << std::dec << " stop=" << stop
              << " count=" << generated << " cycles=" << cycle_count
              << " append=" << appended << " process=" << processed << " KV=" << prefix
              << " host_seconds=" << seconds << std::endl;
    ip.write_register(ack, 1);
    const bool reached_limit = stop == 2 && generated == max_tokens;
    const bool eos = stop == 1 && !result.tokens.empty() &&
                     (result.tokens.back() == 128001 || result.tokens.back() == 128009);
    const bool full = stop == 3 && appended == context_size;
    require(result.state == (0x100 | done) && (reached_limit || (interactive && (eos || full))) &&
            generated == result.tokens.size() && generated > 0 &&
            appended == prompt_end + generated && processed == appended - 1 && prefix == processed,
            "Unexpected generation completion");
    if (interactive) {
        std::cout << "{\"event\":\"done\",\"status\":" << result.state << ",\"reason\":" << stop
                  << ",\"tokens\":" << result.tokens.size() << ",\"generated_count\":" << generated
                  << ",\"append_position\":" << appended << ",\"processing_position\":" << processed
                  << ",\"kv_prefix\":" << prefix << ",\"cycles_mod_2_32\":" << cycle_count
                  << ",\"seconds\":" << seconds << ",\"first_token_seconds\":"
                  << result.first_token_seconds << '}' << std::endl;
    }
    return {std::move(result.tokens), seconds};
}

double generate(xrt::ip& ip, xrt::bo& buffer, const char* label,
                const std::vector<uint32_t>& prompt, const std::vector<uint32_t>& expected, bool banked)
{
    std::cout << label << (prompt.empty() ? " | continuing retained context" : " | prompt IDs:");
    for (const auto token : prompt)
        std::cout << ' ' << token;
    std::cout << std::endl;

    const auto result = generate_tokens(ip, prompt, static_cast<uint32_t>(expected.size()));
    if (result.tokens != expected) {
        report_inference_mismatch(ip, buffer, banked);
        clear_context(ip);
        throw std::runtime_error("FPGA tokens differ from the reference");
    }
    if (banked)
        report_banked_reads(ip, result.seconds);
    std::cout << label << " PASS" << std::endl;
    return result.seconds;
}

void chatbot(xrt::ip& ip)
{
    // Keep the buffers alive while an interrupted frontend's last command drains.
    struct sigaction action{};
    action.sa_handler = interrupt_chatbot;
    sigemptyset(&action.sa_mask);
    require(sigaction(SIGINT, &action, nullptr) == 0, "Could not install chatbot interrupt handler");
    std::signal(SIGPIPE, SIG_IGN);
    std::cout << "{\"event\":\"ready\",\"append_position\":" << ip.read_register(append_position)
              << '}' << std::endl;

    std::string line;
    while (!interrupted && std::getline(std::cin, line) && !interrupted) {
        std::istringstream input(line);
        std::string request, extra;
        input >> request;
        if (request == "clear" && !(input >> extra)) {
            clear_context(ip);
            std::cout << "{\"event\":\"cleared\"}" << std::endl;
            continue;
        }
        uint32_t max_tokens = 0, input_count = 0;
        if (request != "generate" || !(input >> max_tokens >> input_count) ||
            max_tokens == 0 || max_tokens > context_size || input_count == 0 || input_count >= context_size) {
            std::cout << "{\"event\":\"error\",\"message\":\"Invalid generation request\"}" << std::endl;
            continue;
        }
        std::vector<uint32_t> prompt;
        for (uint32_t i = 0; i < input_count; ++i) {
            int64_t token = 0;
            if (!(input >> token) || token < 0 || token >= vocabulary_size)
                break;
            prompt.push_back(static_cast<uint32_t>(token));
        }
        if (prompt.size() != input_count || (input >> extra)) {
            std::cout << "{\"event\":\"error\",\"message\":\"Invalid token list\"}" << std::endl;
            continue;
        }
        if (ip.read_register(append_position) + prompt.size() >= context_size) {
            std::cout << "{\"event\":\"error\",\"message\":\"Context is full. Use /reset.\"}" << std::endl;
            continue;
        }
        if (!interrupted)
            generate_tokens(ip, prompt, max_tokens, true);
    }
    clear_context(ip);
}

void benchmark(xrt::ip& ip, xrt::bo& buffer, bool banked)
{
    // Use the same prompts, expected outputs, and sample count as the Kria RC7 profile.
    const std::vector<uint32_t> continuation{0, 2650, 649, 358, 7945, 499, 3432, 30};
    for (const auto context : {8, 32}) {
        std::vector<uint32_t> prompt{1502, 25};
        prompt.insert(prompt.end(), context - 8, 13);
        prompt.insert(prompt.end(), {22691, 0, 128009, 72803, 25, 220});
        double total_rate = 0;
        for (int repeat = 0; repeat < 2; ++repeat) {
            clear_context(ip);
            generate(ip, buffer, "Benchmark prefill", prompt, {9906}, banked);
            const auto elapsed = generate(ip, buffer, "Benchmark decode", {}, continuation, banked);
            total_rate += continuation.size() / elapsed;
        }
        std::cout << "Context " << context << " | mean decode tokens/s: " << total_rate / 2
                  << std::endl;
    }
}
} // namespace

int main(int argc, char** argv)
{
    try {
        require(argc == 7, "Expected BDF, xclbin, mode, model path, banked flag and channel directory");
        const std::string mode = argv[3];
        const auto probe_only = mode == "probe";
        const auto banked = std::string(argv[5]) == "1";
        auto& log = mode == "chatbot" ? std::cerr : std::cout;
        const auto binary = xrt::xclbin(std::string(argv[2]));
        const auto indices = banked ? banked_indices(binary) : std::vector<int>{};
        std::ifstream model;
        if (!probe_only) {
            model.open(argv[4], std::ios::binary | std::ios::ate);
            require(model && model.tellg() == static_cast<std::streamoff>(model_bytes),
                    "Expected the verified 1,076,318,208-byte model.bin");
            model.seekg(0);
            if (!banked) {
                bool group_found = false;
                for (const auto& bank : binary.get_mems()) {
                    if (bank.get_index() == hbm_group && bank.get_tag() == "MBG[0:3]" && bank.get_used() &&
                        bank.get_base_address() == 0 && bank.get_size_kb() * 1024 >= arena_bytes)
                        group_found = true;
                }
                require(group_found, "XRT metadata lacks the expected shared HBM group 39");
            }
        }

        auto device = xrt::device(std::string(argv[1]));
        log << "Loading BitNet user image on " << argv[1] << std::endl;
        const auto uuid = device.load_xclbin(binary);
        auto ip = xrt::ip(device, uuid, banked ? "bitnet_u55c:{bitnet_u55c_1}" : "bitnet_xrt:{bitnet_xrt_1}");
        probe(ip, banked, log);
        if (probe_only)
            return 0;

        const auto upload_start = Clock::now();
        std::vector<xrt::bo> buffers;
        if (banked) {
            log << "Uploading model and 16 lane images to HBM banks 0 through 18" << std::endl;
            buffers = load_banked(device, model, indices, argv[6]);
        } else {
            log << "Uploading model to shared HBM group " << hbm_group << std::endl;
            buffers.emplace_back(device, arena_bytes, xrt::bo::flags::normal, hbm_group);
            upload_and_verify(buffers.back(), model, 0, model_bytes, arena_bytes, 0);
        }
        log << "HBM upload and model readback PASS ("
                  << std::chrono::duration<double>(Clock::now() - upload_start).count() << " s)" << std::endl;
        if (mode == "chatbot") {
            chatbot(ip);
            return 0;
        }
        auto& scratch = buffers[banked ? 2 : 0];
        clear_context(ip);
        generate(ip, scratch, "BOS smoke", {128000}, {11}, banked);
        clear_context(ip);
        generate(ip, scratch, "Hello demo", {128000, 9906}, {11, 358}, banked);
        if (mode == "bench")
            benchmark(ip, scratch, banked);
        clear_context(ip);
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "FAIL: " << error.what() << '\n';
        return 1;
    }
}
CPP

if [[ $mode == chatbot ]]; then
    python=${BITNET_PYTHON:-python3}
    chat_dir=$build_dir/chat
    libraries=$("$python" -m tools.u55c_chat_assets "$chat_dir")
    {
        printf '#!/usr/bin/env bash\n'
        printf 'exec %q %q %q %q %q %q %q\n' \
            "$run_dir/demo" "$bdf" "$image" "$mode" "$model" "$banked" "$banked_dir"
    } > "$run_dir/transport"
    chmod +x "$run_dir/transport"
    PYTHONPATH="$libraries" "$python" -s -m tools.chat --assets "$chat_dir/tokenizer" \
        --transport "$run_dir/transport" --max-new-tokens "$chat_limit" --irq-timeout-ms 30000
else
    "$run_dir/demo" "$bdf" "$image" "$mode" "$model" "$banked" "$banked_dir"
fi
