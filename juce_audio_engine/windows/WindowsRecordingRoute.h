#pragma once
#include <mmdeviceapi.h>
#include <devicetopology.h>
#include <functiondiscoverykeys_devpkey.h>
#include <devpkey.h>
#include <cfgmgr32.h>
#include <wrl/client.h>
#include <string>
#include <vector>

namespace mixroom_windows_recording {
using Microsoft::WRL::ComPtr;
struct Route { bool knownNonBluetooth = false; std::wstring inputId, outputId; };

inline std::wstring property(IMMDevice *device, const PROPERTYKEY &key) {
    ComPtr<IPropertyStore> store;
    PROPVARIANT value; PropVariantInit(&value);
    std::wstring result;
    if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, &store)) &&
        SUCCEEDED(store->GetValue(key, &value)) && value.vt == VT_LPWSTR && value.pwszVal)
        result = value.pwszVal;
    PropVariantClear(&value);
    return result;
}

// Examine native device-instance ancestry, including the adapter connected to
// the endpoint topology. Friendly names are used only to resolve JUCE's choice,
// never to guess whether a microphone is Bluetooth.
inline void inspectInstance(std::wstring instance, bool &known, bool &bluetooth) {
    for (auto &ch : instance) ch = (wchar_t)towupper(ch);
    if (instance.find(L"BTH") != std::wstring::npos) bluetooth = true;
    DEVINST node;
    if (CM_Locate_DevNodeW(&node, const_cast<wchar_t *>(instance.c_str()), CM_LOCATE_DEVNODE_NORMAL) != CR_SUCCESS) {
        if (instance.find(L"USB#") != std::wstring::npos || instance.find(L"HDAUDIO#") != std::wstring::npos) known = true;
        return;
    }
    for (int depth = 0; depth < 24; ++depth) {
        wchar_t id[MAX_DEVICE_ID_LEN]{};
        if (CM_Get_Device_IDW(node, id, MAX_DEVICE_ID_LEN, 0) != CR_SUCCESS) break;
        std::wstring name(id); for (auto &ch : name) ch = (wchar_t)towupper(ch);
        if (name.find(L"BTH") != std::wstring::npos) bluetooth = true;
        if (name.rfind(L"USB\\", 0) == 0 || name.rfind(L"HDAUDIO\\", 0) == 0 ||
            name.rfind(L"INTELAUDIO\\", 0) == 0 || name.rfind(L"PCI\\", 0) == 0) known = true;
        DEVINST parent;
        if (CM_Get_Parent(&parent, node, 0) != CR_SUCCESS) break;
        node = parent;
    }
}

inline bool knownNonBluetooth(IMMDevice *device) {
    bool known = false, bluetooth = false;
    inspectInstance(property(device, PKEY_Device_InstanceId), known, bluetooth);
    ComPtr<IDeviceTopology> topology;
    if (SUCCEEDED(device->Activate(__uuidof(IDeviceTopology), CLSCTX_ALL, nullptr,
            reinterpret_cast<void **>(topology.GetAddressOf())))) {
        UINT count = 0; topology->GetConnectorCount(&count);
        for (UINT i = 0; i < count; ++i) {
            ComPtr<IConnector> connector;
            LPWSTR adapter = nullptr;
            if (SUCCEEDED(topology->GetConnector(i, &connector)) &&
                SUCCEEDED(connector->GetDeviceIdConnectedTo(&adapter)) && adapter) {
                inspectInstance(adapter, known, bluetooth); CoTaskMemFree(adapter);
            }
        }
    }
    return known && !bluetooth;
}

inline ComPtr<IMMDevice> resolve(IMMDeviceEnumerator *enumerator, EDataFlow flow,
                                 const juce::String &selected) {
    ComPtr<IMMDevice> result;
    if (selected.isEmpty()) { enumerator->GetDefaultAudioEndpoint(flow, eConsole, &result); return result; }
    ComPtr<IMMDeviceCollection> devices;
    if (FAILED(enumerator->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, &devices))) return result;
    UINT count = 0; devices->GetCount(&count);
    for (UINT i = 0; i < count; ++i) {
        ComPtr<IMMDevice> candidate; devices->Item(i, &candidate);
        if (candidate && juce::String(property(candidate.Get(), PKEY_Device_FriendlyName).c_str()) == selected) {
            if (result) return {}; // Duplicate display names cannot prove an identity.
            result = candidate;
        }
    }
    return result;
}

inline Route current(JuceEngine &engine) {
    const HRESULT initialized = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    Route route;
    ComPtr<IMMDeviceEnumerator> enumerator;
    if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
            IID_PPV_ARGS(&enumerator)))) {
        auto input = resolve(enumerator.Get(), eCapture, engine.getCurrentInputDeviceName());
        auto output = resolve(enumerator.Get(), eRender, engine.getCurrentOutputDeviceName());
        if (input && output) {
            LPWSTR id = nullptr;
            if (SUCCEEDED(input->GetId(&id))) { route.inputId = id; CoTaskMemFree(id); }
            id = nullptr;
            if (SUCCEEDED(output->GetId(&id))) { route.outputId = id; CoTaskMemFree(id); }
            route.knownNonBluetooth = !route.inputId.empty() && !route.outputId.empty() &&
                knownNonBluetooth(input.Get()) && knownNonBluetooth(output.Get());
        }
    }
    enumerator.Reset();
    if (SUCCEEDED(initialized)) CoUninitialize();
    return route;
}
}

namespace mixroom_windows_recording {
inline bool microphonePrivacyAllowed() {
    for (const auto root : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
        for (const auto path : {
            L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager\\ConsentStore\\microphone",
            L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager\\ConsentStore\\microphone\\NonPackaged"}) {
            wchar_t value[32]{}; DWORD size = sizeof(value);
            if (RegGetValueW(root, path, L"Value", RRF_RT_REG_SZ, nullptr, value, &size) == ERROR_SUCCESS &&
                _wcsicmp(value, L"Deny") == 0) return false;
        }
    }
    return true; // Native device opening remains authoritative if no policy is present.
}
}
