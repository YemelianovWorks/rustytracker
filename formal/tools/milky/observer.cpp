#include "XModule.h"
#include <iostream>
#include <stdexcept>
#include <string>

static void text(const char* value, unsigned capacity) {
    std::cout << '"';
    for (unsigned i = 0; i < capacity && value[i]; ++i) {
        const auto byte = static_cast<unsigned char>(value[i]);
        if (byte == '"' || byte == '\\') std::cout << '\\';
        if (byte < 32 || byte > 126) throw std::runtime_error("M1 text profile requires printable ASCII");
        std::cout << value[i];
    }
    std::cout << '"';
}

static void envelope(const TEnvelope* e) {
    std::cout << "{\"points\":[";
    if (e) for (unsigned n = 0; n < e->num; ++n) {
        if (n) std::cout << ',';
        std::cout << '[' << e->env[n][0] << ',' << e->env[n][1] << ']';
    }
    std::cout << "],\"point_count\":" << unsigned(e ? e->num : 0)
        << ",\"sustain\":" << unsigned(e ? e->sustain : 0)
        << ",\"loop_start\":" << unsigned(e ? e->loops : 0)
        << ",\"loop_end\":" << unsigned(e ? e->loope : 0)
        << ",\"flags\":" << unsigned(e ? e->type : 0) << '}';
}

int main(int argc, char** argv) {
    try {
        XModule module;
        if (argc == 3 && std::string(argv[1]) == "--empty") {
            const int channels = std::stoi(argv[2]);
            if (channels < 1 || channels > 32) throw std::runtime_error("channel budget");
            module.createEmptySong(true, true, channels);
        } else if (argc == 2) {
            if (module.loadModule(argv[1], false) != 0) throw std::runtime_error("reference loader rejected module");
        } else throw std::runtime_error("usage: milky_observer module | --empty channels");
        const auto& h = module.header;
        if (h.channum > 32 || h.patnum > 16 || h.insnum > 128 || h.smpnum > 2048)
            throw std::runtime_error("observation size budget");
        std::cout << "{\"header\":{\"title\":"; text(h.name, 20);
        std::cout << ",\"active\":" << h.channum << ",\"linear\":" << (h.freqtab ? "true" : "false")
            << ",\"is_mod\":" << (module.getType() == XModule::ModuleType_MOD ? "true" : "false")
            << ",\"bpm\":" << h.speed << ",\"speed\":" << h.tempo << ",\"main_volume\":" << h.mainvol
            << ",\"restart\":" << h.restart << "},\"orders\":[";
        for (unsigned i = 0; i < h.ordnum; ++i) { if (i) std::cout << ','; std::cout << unsigned(h.ord[i]); }
        std::cout << "],\"patterns\":[";
        for (unsigned i = 0; i < h.patnum; ++i) {
            if (i) std::cout << ',';
            const auto& p = module.phead[i];
            if (p.rows > 128 || p.channum > 32 || p.effnum > 2) throw std::runtime_error("pattern budget");
            std::cout << "{\"rows\":" << p.rows << ",\"allocated\":" << unsigned(p.channum)
                << ",\"effect_slots\":" << unsigned(p.effnum) << ",\"cells\":[";
            const unsigned stride = 2 + 2 * p.effnum;
            for (unsigned cell = 0; cell < p.rows * p.channum; ++cell) {
                if (cell) std::cout << ',';
                std::cout << '[';
                for (unsigned field = 0; field < stride; ++field) {
                    if (field) std::cout << ',';
                    std::cout << unsigned(p.patternData ? p.patternData[cell * stride + field] : 0);
                }
                std::cout << ']';
            }
            std::cout << "]}";
        }
        std::cout << "],\"instruments\":[";
        unsigned firstSample = 0;
        for (unsigned i = 0; i < h.insnum; ++i) {
            if (i) std::cout << ',';
            const auto& inst = module.instr[i];
            const unsigned base = module.getType() == XModule::ModuleType_XM ? i * 16 : firstSample;
            if (base + inst.samp > h.smpnum) throw std::runtime_error("sample slot bounds");
            std::cout << "{\"name\":"; text(inst.name, 22);
            std::cout << ",\"note_map\":[";
            for (unsigned n = 0; n < 96; ++n) {
                if (n) std::cout << ',';
                if (inst.snum[n] < 0) std::cout << "null"; else std::cout << inst.snum[n];
            }
            std::cout << "],\"slots\":[";
            for (unsigned slot = 0; slot < inst.samp; ++slot) {
                if (slot) std::cout << ',';
                std::cout << base + slot;
            }
            firstSample += inst.samp;
            const auto* s = inst.samp ? &module.smp[base] : nullptr;
            if (s && (s->venvnum > module.numVEnvs || s->penvnum > module.numPEnvs))
                throw std::runtime_error("envelope reference bounds");
            std::cout << "],\"volume_envelope\":";
            envelope(s && s->venvnum ? &module.venvs[s->venvnum - 1] : nullptr);
            std::cout << ",\"pan_envelope\":";
            envelope(s && s->penvnum ? &module.penvs[s->penvnum - 1] : nullptr);
            std::cout << ",\"vibrato\":[" << unsigned(s ? s->vibtype : 0) << ','
                << unsigned(s ? s->vibsweep : 0) << ',' << unsigned(s ? s->vibdepth : 0)
                << ',' << unsigned(s ? s->vibrate : 0) << "],\"fadeout\":" << (s ? s->volfade : inst.volfade) << '}';
        }
        std::cout << "],\"samples\":[";
        for (unsigned i = 0; i < h.smpnum; ++i) {
            if (i) std::cout << ',';
            auto& s = module.smp[i];
            if (s.samplen > 4096) throw std::runtime_error("sample budget");
            if (s.samplen && !s.sample) throw std::runtime_error("missing nonempty PCM storage");
            std::cout << "{\"name\":"; text(s.name, 22);
            std::cout << ",\"bits\":" << ((s.type & 16) ? 16 : 8)
                << ",\"length\":" << s.samplen << ",\"loop_start\":" << s.loopstart
                << ",\"loop_length\":" << s.looplen << ",\"loop_kind\":" << (s.type & 3)
                << ",\"volume\":" << unsigned(s.vol) << ",\"pan\":" << unsigned(s.pan)
                << ",\"finetune\":" << int(s.finetune) << ",\"relative_note\":" << int(s.relnote)
                << ",\"flags\":" << unsigned(s.flags) << ",\"fadeout\":" << s.volfade
                << ",\"sample_type\":" << unsigned(s.type) << ",\"pcm\":[";
            for (unsigned n = 0; n < s.samplen; ++n) {
                if (n) std::cout << ',';
                std::cout << s.getSampleValue(n);
            }
            std::cout << "]}";
        }
        std::cout << "]}\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
