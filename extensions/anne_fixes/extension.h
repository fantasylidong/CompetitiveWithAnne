#ifndef _INCLUDE_ANNE_FIXES_EXTENSION_H_
#define _INCLUDE_ANNE_FIXES_EXTENSION_H_

#if defined(_WIN32) && !defined(NOMINMAX)
#define NOMINMAX
#endif

#include "smsdk_ext.h"
#include <CDetour/detours.h>
#include <extensions/ISDKHooks.h>

class AnneFixesExtension final :
    public SDKExtension,
    public ISMEntityListener,
    public IClientListener,
    public IPluginsListener
{
public:
    bool SDK_OnLoad(char *error, size_t maxlength, bool late) override;
    void SDK_OnAllLoaded() override;
    void SDK_OnUnload() override;
    void NotifyInterfaceDrop(SMInterface *pInterface) override;
    bool SDK_OnMetamodLoad(ISmmAPI *ismm, char *error, size_t maxlength, bool late) override;
    bool SDK_OnMetamodUnload(char *error, size_t maxlength) override;

public: // ISMEntityListener
    void OnEntityCreated(CBaseEntity *pEntity, const char *classname) override;
    void OnEntityDestroyed(CBaseEntity *pEntity) override;

public: // IClientListener
    void OnClientPutInServer(int client) override;
    void OnClientDisconnected(int client) override;

public: // IPluginsListener
    void OnPluginLoaded(IPlugin *plugin) override;
    void OnPluginUnloaded(IPlugin *plugin) override;
    void OnPluginPauseChange(IPlugin *plugin, bool paused) override;

public:
    void Hook_LevelShutdown();
};

extern AnneFixesExtension g_AnneFixes;
extern CGlobalVars *gpGlobals;

#endif
