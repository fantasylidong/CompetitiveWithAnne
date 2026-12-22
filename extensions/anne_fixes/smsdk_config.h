#ifndef _INCLUDE_ANNE_FIXES_CONFIG_H_
#define _INCLUDE_ANNE_FIXES_CONFIG_H_

#define SMEXT_CONF_NAME          "Anne Fixes"
#define SMEXT_CONF_DESCRIPTION   "Aggregated native engine, collision, movement, shooting, and hitbox fixes for AnneHappy"
#define SMEXT_CONF_VERSION       "1.4.0"
#define SMEXT_CONF_AUTHOR        "AnneHappy"
#define SMEXT_CONF_URL           "https://github.com/morzlee/CompetitiveWithAnne"
#define SMEXT_CONF_LOGTAG        "ANNE-FIXES"
#define SMEXT_CONF_LICENSE       "GPL"
#define SMEXT_CONF_DATESTRING    __DATE__

#define SMEXT_LINK(name) SDKExtension *g_pExtensionIface = name;

#define SMEXT_CONF_METAMOD
#define SMEXT_ENABLE_FORWARDSYS
#define SMEXT_ENABLE_GAMECONF
#define SMEXT_ENABLE_GAMEHELPERS
#define SMEXT_ENABLE_PLAYERHELPERS
#define SMEXT_ENABLE_PLUGINSYS

#endif
