// ModelCatalog.js -- curated download suggestions + hardware-fit logic (REAL).
//
// The *authoritative* list of what's installed comes from the backend at
// runtime (Ollama /api/tags, llama.cpp /v1/models + local .gguf scan). This
// file only adds:
//   * SUGGESTIONS: popular, well-known models you can pull, with rough sizes
//   * QUANTS:      quantization choices + size multipliers
//   * fit/recommend against your REAL detected hardware
// Sizes are approximate on-disk for the default quant; numbers shown as estimates.

.pragma library

var QUANTS = [
    { id: "Q4_K_M", label: "Q4_K_M", note: "best size/quality balance (default)", sizeFactor: 1.00 },
    { id: "Q5_K_M", label: "Q5_K_M", note: "a bit better quality, ~15% bigger", sizeFactor: 1.18 },
    { id: "Q8_0",   label: "Q8_0",   note: "near-lossless, ~2x bigger",          sizeFactor: 1.95 },
    { id: "F16",    label: "F16",    note: "full precision, ~4x bigger",         sizeFactor: 3.90 }
];

// kind: chat | code | reasoning | vision
var SUGGESTIONS = [
    { id: "llama3.2:1b",     name: "Llama 3.2 1B",      family: "Meta Llama", kind: "chat",      paramsB: 1.2,  sizeGB: 0.8,  minRAMGB: 4,  minVRAMGB: 1,  contextK: 128, blurb: "Tiny and fast; runs on anything, even CPU-only." },
    { id: "llama3.2:3b",     name: "Llama 3.2 3B",      family: "Meta Llama", kind: "chat",      paramsB: 3.2,  sizeGB: 2.0,  minRAMGB: 6,  minVRAMGB: 3,  contextK: 128, blurb: "Small all-rounder; comfortable on 8 GB RAM." },
    { id: "qwen3.5:4b",      name: "Qwen 3.5 4B",       family: "Alibaba Qwen", kind: "chat",    paramsB: 4.2,  sizeGB: 3.3,  minRAMGB: 8,  minVRAMGB: 4,  contextK: 256, blurb: "Strong 4B with vision + tools + thinking; fits a 4 GB GPU." },
    { id: "qwen2.5:7b",      name: "Qwen 2.5 7B",       family: "Alibaba Qwen", kind: "chat",    paramsB: 7.6,  sizeGB: 4.7,  minRAMGB: 10, minVRAMGB: 6,  contextK: 128, blurb: "Strong general chat; good default on mid-range." },
    { id: "qwen2.5-coder:7b",name: "Qwen 2.5 Coder 7B", family: "Alibaba Qwen", kind: "code",    paramsB: 7.6,  sizeGB: 4.7,  minRAMGB: 10, minVRAMGB: 6,  contextK: 128, blurb: "Tuned for code + repo questions; pairs well with file access." },
    { id: "llama3.1:8b",     name: "Llama 3.1 8B",      family: "Meta Llama", kind: "chat",      paramsB: 8.0,  sizeGB: 4.9,  minRAMGB: 10, minVRAMGB: 6,  contextK: 128, blurb: "Well-rounded 8B; long 128k context." },
    { id: "mistral:7b",      name: "Mistral 7B",        family: "Mistral AI", kind: "chat",      paramsB: 7.2,  sizeGB: 4.1,  minRAMGB: 9,  minVRAMGB: 5,  contextK: 32,  blurb: "Fast 7B classic; good latency on modest GPUs." },
    { id: "gemma2:9b",       name: "Gemma 2 9B",        family: "Google", kind: "chat",          paramsB: 9.2,  sizeGB: 5.4,  minRAMGB: 12, minVRAMGB: 7,  contextK: 8,   blurb: "Careful instruction following; strong for its size." },
    { id: "deepseek-r1:7b",  name: "DeepSeek R1 7B",    family: "DeepSeek", kind: "reasoning",   paramsB: 7.6,  sizeGB: 4.7,  minRAMGB: 10, minVRAMGB: 6,  contextK: 128, blurb: "Distilled reasoning; thinks before answering." },
    { id: "qwen2.5:14b",     name: "Qwen 2.5 14B",      family: "Alibaba Qwen", kind: "chat",    paramsB: 14.8, sizeGB: 9.0,  minRAMGB: 18, minVRAMGB: 12, contextK: 128, blurb: "Noticeably better than 7B; wants 12 GB+ VRAM." },
    { id: "qwen2.5-coder:14b",name: "Qwen 2.5 Coder 14B",family: "Alibaba Qwen", kind: "code",   paramsB: 14.8, sizeGB: 9.0,  minRAMGB: 18, minVRAMGB: 12, contextK: 128, blurb: "Stronger coding + repo agent; wants 12 GB+ VRAM." },
    { id: "qwen2.5-vl:7b",   name: "Qwen 2.5 VL 7B",    family: "Alibaba Qwen", kind: "vision",  paramsB: 8.3,  sizeGB: 6.0,  minRAMGB: 12, minVRAMGB: 8,  contextK: 128, blurb: "Vision-language; can look at images as well as text." },
    { id: "llama3.1:70b",    name: "Llama 3.1 70B",     family: "Meta Llama", kind: "chat",      paramsB: 70.6, sizeGB: 40.0, minRAMGB: 48, minVRAMGB: 44, contextK: 128, blurb: "Frontier-class open model; big GPU or lots of RAM." }
];

// ---------------------------------------------------------------------------
// hardware fit (hw = detected; see helper/detect-hardware.sh)
// ---------------------------------------------------------------------------
function tier(hw) {
    var vram = hw.vramGB || 0, ram = hw.ramGB || 0;
    if (vram >= 24) return { id: "xl", label: "70B-class", maxParamsB: 70, basis: "GPU" };
    if (vram >= 12) return { id: "l",  label: "14B-class", maxParamsB: 14, basis: "GPU" };
    if (vram >= 8)  return { id: "m",  label: "8-9B-class", maxParamsB: 9, basis: "GPU" };
    if (vram >= 4)  return { id: "s",  label: "4-7B-class", maxParamsB: 7, basis: "GPU + CPU" };
    if (ram >= 32)  return { id: "m-cpu", label: "14B-class (CPU)", maxParamsB: 14, basis: "CPU RAM" };
    if (ram >= 16)  return { id: "s-cpu", label: "7-8B-class (CPU)", maxParamsB: 8, basis: "CPU RAM" };
    if (ram >= 8)   return { id: "xs-cpu", label: "3-4B-class (CPU)", maxParamsB: 4, basis: "CPU RAM" };
    return { id: "tiny", label: "1B-class (CPU)", maxParamsB: 1, basis: "CPU RAM" };
}

function fit(model, hw, quantFactor) {
    var size = (model.sizeGB || 0) * (quantFactor || 1.0);
    var disk = hw.diskFreeGB;
    if (disk != null && disk >= 0 && disk < size + 1) return "too-big";
    var vram = hw.vramGB || 0;
    if (model.minVRAMGB != null && vram >= model.minVRAMGB * (quantFactor || 1.0)) return "gpu";
    if (vram > 0 && vram >= size * 1.1) return "gpu";                 // model file fits in VRAM
    if (model.minRAMGB != null && (hw.ramGB || 0) * 0.75 >= model.minRAMGB * (quantFactor || 1.0)) return "cpu";
    if (model.minVRAMGB == null && model.minRAMGB == null) return "cpu"; // unknown (already installed)
    return "too-big";
}
function fitLabel(f) { return f === "gpu" ? "fits GPU" : f === "cpu" ? "CPU offload" : "too big"; }

function recommend(hw, quantFactor, installedIds) {
    installedIds = installedIds || [];
    return SUGGESTIONS.map(function (m) {
        return { model: m, fit: fit(m, hw, quantFactor), installed: installedIds.indexOf(m.id) >= 0 };
    }).filter(function (s) { return s.fit !== "too-big"; }).sort(function (a, b) {
        var fa = a.fit === "gpu" ? 0 : 1, fb = b.fit === "gpu" ? 0 : 1;
        if (fa !== fb) return fa - fb;
        return b.model.paramsB - a.model.paramsB;
    });
}

function estLoadedGB(model, quantFactor) {
    return Math.round((model.sizeGB || 0) * (quantFactor || 1.0) * 1.15 * 10) / 10;
}

function pullCommand(backend, modelId, quant) {
    if (backend === "ollama") return "ollama pull " + modelId;
    return "llama-server -m <local-model.gguf>   # put the GGUF in your models folder first";
}
