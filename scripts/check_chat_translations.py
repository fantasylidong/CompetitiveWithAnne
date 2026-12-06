#!/usr/bin/env python3
"""Enforce multi-language chat output and translation phrase parity."""

from __future__ import annotations

import os
import re
import sys
from collections import Counter
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SOURCE_ROOT = REPO_ROOT / "addons" / "sourcemod" / "scripting"
TRANSLATIONS_ROOT = REPO_ROOT / "addons" / "sourcemod" / "translations"

EXCLUDED_PREFIXES = (
    "archive/",
    "disabled/",
    "dev_plugins/",
    "sourcemod/",
)

# Wrapper functions whose string argument is already a translation phrase key.
# Note: StatsPrintToChatRaw / StatsPrintToChatRaw2 send raw un-translated text
# and are intentionally NOT exempted here.
PHRASE_KEY_WRAPPERS = {
    "MPrintToChatAll",
    "StatsPrintToChat",
    "StatsPrintToChat2",
    "StatsPrintToChatAll",
    "StatsPrintToChatAll2",
    "StatsPrintToChatAllPreFormatted",
    "StatsPrintToChatAllPreFormatted2",
    "StatsPrintToChatPreFormatted",
    "StatsPrintToChatPreFormatted2",
    "StatsPrintToChatTeam",
}

# Frozen allowlist of pre-existing legacy untranslated strings in
# *PrintToChat* / *ReplyToCommand* / *ShowActivity* / StatsPrintToChatRaw*.
# New occurrences anywhere (including in these files) are forbidden.
LEGACY_CHAT_ALLOWLIST: dict[tuple[str, str, tuple[str, ...]], int] = {
    ('adminmenu_mission_list.sp', 'ReplyToCommand', ('Forcing regeneration of map translation files...',)): 1,
    ('adminmenu_mission_list.sp', 'ReplyToCommand', ('VPKs and missions reloaded.',)): 1,
    ('anticheat/l4d2_nobhaps.sp', 'ReplyToCommand', ('Bunnyhop is %s for survivors!', 'allowed', 'blocked')): 1,
    ('anticheat/l4d2_nobhaps.sp', 'ReplyToCommand', ('Bunnyhop is allowed for everyone!',)): 1,
    ('anticheat/l4d2_nobhaps.sp', 'ReplyToCommand', ('[Infected] Bunnyhop is %s for %s zombie class!', 'allowed', 'blocked')): 1,
    ('confoglcompmod/ClientSettings.sp', 'ReplyToCommand', ('[Confogl] Tracked Client CVars (Total %d)',)): 1,
    ('confoglcompmod/CvarSettings.sp', 'ReplyToCommand', ('[Confogl] CVar tracking has not been started!! THIS SHOULD NOT OCCUR DURING A MATCH!',)): 2,
    ('confoglcompmod/CvarSettings.sp', 'ReplyToCommand', ('[Confogl] Enforced Server CVars (Total %d)',)): 1,
    ('confoglcompmod/CvarSettings.sp', 'ReplyToCommand', ('[Confogl] Server CVar: %s, Desired Value: %s, Current Value: %s',)): 2,
    ('confoglcompmod/CvarSettings.sp', 'ReplyToCommand', ('[Confogl] To see more CVars, use confogl_cvarsettings %d',)): 2,
    ('confoglcompmod/EntityRemover.sp', 'ReplyToCommand', ('[ER] Reloading EntityRemoveData',)): 1,
    ('confoglcompmod/MapInfo.sp', 'ReplyToCommand', ('%s has been added to %s.',)): 1,
    ('confoglcompmod/MapInfo.sp', 'ReplyToCommand', ('Move a few feet from the medkits and enter this command again to set the start_dist for this point',)): 1,
    ('confoglcompmod/MapInfo.sp', 'ReplyToCommand', ('Move to the farthest point in the saferoom and enter this command again to set start_extra_dist for this point',)): 1,
    ('confoglcompmod/MapInfo.sp', 'ReplyToCommand', ('Move to the farthest point in the saferoom and enter this command again to set the end_dist for this point',)): 1,
    ('confoglcompmod/MapInfo.sp', 'ReplyToCommand', ('Move to the location of the medkits, then enter the point type (start_point or end_point)',)): 1,
    ('confoglcompmod/MapInfo.sp', 'ReplyToCommand', ('Please enter the location type: start_point, end_point',)): 1,
    ('confoglcompmod/MapInfo.sp', 'ReplyToCommand', ('mapinfo.txt has been updated!',)): 1,
    ('confoglcompmod/UnreserveLobby.sp', 'ReplyToCommand', ('[Confogl] Removed lobby reservation.',)): 1,
    ('extend/chatlog.sp', 'PrintToConsole', ('[chatlog] Triggered chat_audit_ignore reload.',)): 1,
    ('extend/chatlog.sp', 'PrintToConsole', ('[chatlog] chat_audit_ignore is not ready yet.',)): 1,
    ('extend/fornite_l4d.sp', 'ReplyToCommand', ('换子弹的时候你跳鸡毛舞',)): 2,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 今日全服聊天次数已用完（每日 %d 次）。',)): 1,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 今日找队友次数已用完（每日 %d 次）。',)): 1,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 你当前没有全服聊天次数。',)): 1,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 你当前没有找队友次数。',)): 1,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 全服聊天当前未启用。',)): 2,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 只有游戏内玩家可以使用找队友功能。',)): 1,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 只有游戏内玩家可以发送全服聊天。',)): 1,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 找队友信息已发送给所有旁观玩家。',)): 2,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 数据库尚未连接，请稍后再试。',)): 4,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 无法获取你的 SteamID64，请稍后再试。',)): 2,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 无法获取你的 SteamID，请稍后再试。',)): 2,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 检查今日找队友次数失败，请稍后再试。',)): 1,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 检查今日次数失败，请稍后再试。',)): 1,
    ('extend/global_chat.sp', 'ReplyToCommand', ('[全服] 用法: !qf <内容>',)): 1,
    ('extend/gnome.sp', 'PrintToConsole', ('[Gnome] %d) %f %f %f',)): 1,
    ('extend/gnome.sp', 'PrintToConsole', ('[Gnome] Total: %d.',)): 1,
    ('extend/gnome.sp', 'ReplyToCommand', ('[Gnome] Command can only be used %s', 'in game on a dedicated server.', 'in chat on a Listen server.')): 4,
    ('extend/gnome.sp', 'ReplyToCommand', ('[SM] Plugin turned off.',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] Cookie还没有加载，请稍等片刻.',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] Fire %i functions, res: %i!',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 你现在已经不在匿名模式了. 你的分数称号是 %s',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 你现在是匿名的. 你的分数称号是 %s',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 你的称号已经不可见.',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 你的称号已经能被看见.',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 当前队伍名字是: %s',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 必须在游戏中才能使用.',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 没有获得任何称号.',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 称号成功被加载!',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 称号还没有加载.',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 这命令只能在游戏中使用.',)): 1,
    ('extend/hextags.sp', 'ReplyToCommand', ('[SM] 这项功能没有启用.',)): 1,
    ('extend/hextags_lite.sp', 'CPrintToChat', ('{green}[HexTags] {default}称号已更新！',)): 1,
    ('extend/hextags_lite.sp', 'CPrintToChat', ('{red}[HexTags] {default}没有可用的称号',)): 1,
    ('extend/hextags_lite.sp', 'CPrintToChat', ('{red}[HexTags] {default}配置文件加载失败',)): 1,
    ('extend/hextags_lite.sp', 'ReplyToCommand', ('[HexTags] 称号已显示',)): 1,
    ('extend/hextags_lite.sp', 'ReplyToCommand', ('[HexTags] 称号已隐藏',)): 1,
    ('extend/hextags_lite.sp', 'ReplyToCommand', ('[HexTags] 该命令只能在游戏中使用。',)): 1,
    ('extend/hextags_lite.sp', 'ReplyToCommand', ('[HexTags] 配置重新加载完成！',)): 1,
    ('extend/join.sp', 'PrintToConsole', ('[AnneDonate] Open donate url: %s',)): 1,
    ('extend/join.sp', 'ReplyToCommand', ('[AnneDonate] 已重新读取赞助配置，共 %d 个档位。',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('  enable=%d see_others=%d share_scope=%d',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('  size=%.1f gap=%.1f alpha=%d',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('  summode=%d sgmerge=%d',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('  xoff=%.1f yoff=%.1f showdist=%.1f',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] ---- Cookie Dump ----',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] ---- DB Status ----',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Cookie object is NULL.',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Current settings in memory:',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] DBStat async query failed: %s',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Forced cookie save done.',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] LoadState=%d UseMySQL=%d',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Probe: SELECT 1 OK.',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Probe: SELECT 1 failed.',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Probe: SQL_Connect FAILED: %s',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Probe: SQL_SetCharset utf8mb4 -> %s', 'OK', 'FAILED')): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Raw cookie: %s', '(empty)')): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Ready=%d Connecting=%d Handle=%p Now=%.2f',)): 1,
    ('extend/l4d2_damage_show.sp', 'PrintToConsole', ('[DMGSHOW] Session charset: client=%s connection=%s results=%s coll=%s',)): 1,
    ('extend/l4d2_hitsound.sp', 'ReplyToCommand', ('[hitsound] sm_snd 只能由游戏内玩家使用。',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('------------------ Plugin Cvars (l4d2_scripted_hud) ------------------',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('-------------------------- HUD Texts (data)---------------------------',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('HUD 1 Flags : %i',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('HUD 2 Flags : %i',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('HUD 3 Flags : %i',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('HUD 4 Flags : %i',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('HUD1 : \\"%s\\"',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('HUD2 : \\"%s\\"',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('HUD3 : \\"%s\\"',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('HUD4 : \\"%s\\"',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_enable : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_background : %i (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_beep : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_blink : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_blink_tank : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_flag_debug : %i (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_height : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_team : %i (%s)', 'ALL', 'SURVIVOR', 'INFECTED')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_text : \\"%s\\"',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_text_align : %i (%s)', 'LEFT', 'CENTER', 'RIGHT')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_visible : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_width : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_x : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_x_direction : %i (%s)', 'Left to Right', 'Right to Left')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_x_max : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_x_min : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_x_speed : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_y : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_y_direction : %i (%s)', 'Top to Bottom', 'Bottom to Top')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_y_max : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_y_min : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud1_y_speed : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_background : %i (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_beep : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_blink : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_blink_tank : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_flag_debug : %i (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_height : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_team : %i (%s)', 'ALL', 'SURVIVOR', 'INFECTED')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_text : \\"%s\\"',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_text_align : %i (%s)', 'LEFT', 'CENTER', 'RIGHT')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_visible : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_width : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_x : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_x_direction : %i (%s)', 'Left to Right', 'Right to Left')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_x_max : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_x_min : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_x_speed : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_y : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_y_direction : %i (%s)', 'Top to Bottom', 'Bottom to Top')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_y_max : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_y_min : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud2_y_speed : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_background : %i (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_beep : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_blink : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_blink_tank : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_flag_debug : %i (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_height : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_team : %i (%s)', 'ALL', 'SURVIVOR', 'INFECTED')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_text : \\"%s\\"',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_text_align : %i (%s)', 'LEFT', 'CENTER', 'RIGHT')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_visible : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_width : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_x : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_x_direction : %i (%s)', 'Left to Right', 'Right to Left')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_x_max : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_x_min : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_x_speed : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_y : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_y_direction : %i (%s)', 'Top to Bottom', 'Bottom to Top')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_y_max : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_y_min : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud3_y_speed : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_background : %i (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_beep : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_blink : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_blink_tank : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_flag_debug : %i (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_height : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_team : %i (%s)', 'ALL', 'SURVIVOR', 'INFECTED')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_text : \\"%s\\"',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_text_align : %i (%s)', 'LEFT', 'CENTER', 'RIGHT')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_visible : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_width : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_x : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_x_direction : %i (%s)', 'Left to Right', 'Right to Left')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_x_max : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_x_min : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_x_speed : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_y : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_y_direction : %i (%s)', 'Top to Bottom', 'Bottom to Top')): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_y_max : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_y_min : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_hud4_y_speed : %.4f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_source_teams : \\"%s\\"',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_update_interval : %.1f',)): 1,
    ('extend/l4d2_scripted_hud.sp', 'PrintToConsole', ('l4d2_scripted_hud_version : %s',)): 1,
    ('extend/l4d_hats.sp', 'ReplyToCommand', ('Usage: sm_hatclient <#userid|name> [hat name or hat index: 0-128 (MAX_HATS)].',)): 1,
    ('extend/l4d_hats.sp', 'ReplyToCommand', ("[Hat] Set '%N' to '%s'",)): 1,
    ('extend/l4d_player_count_unload_mode.sp', 'ReplyToCommand', ('[Peak] 当前使用时间段判定模式。现在不在限制时间段内。',)): 1,
    ('extend/l4d_player_count_unload_mode.sp', 'ReplyToCommand', ('[Peak] 当前使用时间段判定模式。现在在限制时间段内。',)): 1,
    ('extend/l4d_player_count_unload_mode.sp', 'ReplyToCommand', ('[Peak] 当前处于高峰期。全服有玩家服务器: %d/%d (%.1f%%)，阈值: %.0f%%，本轮锁定剩余: %d 分钟，实时占比%s达到阈值。本服好服务器: %s。规则：好服务器始终保留给%d人及以上模式；高峰期非好服务器也不开放单人模式；管理员在场免疫。', '已', '未', '是', '否')): 1,
    ('extend/l4d_player_count_unload_mode.sp', 'ReplyToCommand', ('[Peak] 当前未进入高峰期。全服有玩家服务器: %d/%d (%.1f%%)，阈值: %.0f%%。本服好服务器: %s。规则：好服务器始终保留给%d人及以上模式；高峰期非好服务器也不开放单人模式；管理员在场免疫。', '是', '否')): 1,
    ('extend/l4d_player_count_unload_mode.sp', 'ReplyToCommand', ('[Peak] 数据库尚未连接完成，暂时无法查询全服高峰期状态。',)): 1,
    ('extend/l4d_player_count_unload_mode.sp', 'ReplyToCommand', ('[Peak] 查询失败或数据库未就绪，请查看 SourceMod error 日志。',)): 1,
    ('extend/l4d_player_count_unload_mode.sp', 'ReplyToCommand', ('[Peak] 正在查询全服高峰期状态...',)): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('---------------- Plugin Cvars (l4d_random_beam_item) -----------------',)): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('---------------------------- Player Beams ----------------------------',)): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('----------------------------- Array List -----------------------------',)): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('Database : %s', 'ready', 'not ready')): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('Group %s : %i player(s) turned on',)): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('SendProxy : %s', 'loaded', 'not loaded')): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('g_alPluginEntities count : %i',)): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('l4d_random_beam_item_edict_limit : %i',)): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('l4d_random_beam_item_enable : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('l4d_random_beam_item_min_brightness : %.1f',)): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('l4d_random_beam_item_player_edict_limit : %i',)): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('l4d_random_beam_item_remove_spawner : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('l4d_random_beam_item_use_glow_color : %b (%s)', 'true', 'false')): 1,
    ('extend/l4d_random_beam_item.sp', 'PrintToConsole', ('l4d_random_beam_item_version : %s',)): 1,
    ('extend/l4d_safe_door_spam.sp', 'ReplyToCommand', ('Locked door %d dropped',)): 1,
    ('extend/l4d_safe_door_spam.sp', 'ReplyToCommand', ('Locked door not found.',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearDatabaseConfirm',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearDatabaseServerDisabled',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearDatabaseStarted',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearMapsRollback',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearPlayersRollback',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearQueryFailed',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearRanksSuccess',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearStatsFailure',)): 4,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearStatsSuccess',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_ClearTimedMapsRollback',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_CommandInGameOnly',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_CommandUnavailableFromServer',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_CurrentMapTimeConsole',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_FastQueryError',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_FastQueryFailed',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_MapTimerNotStarted',)): 1,
    ('extend/l4d_stats/commands_menus.inc', 'StatsPrintToConsolePhrase', ('L4DStats_RankMuteUsage',)): 1,
    ('extend/l4d_stats/output_rank_timing.inc', 'StatsPrintToConsolePhrase', ('L4DStats_MotdCreateFailed',)): 1,
    ('extend/l4d_stats/output_rank_timing.inc', 'StatsPrintToConsolePhrase', ('L4DStats_MotdPrepareFailed',)): 1,
    ('extend/l4d_stats/output_rank_timing.inc', 'StatsPrintToConsolePhrase', ('L4DStats_MotdUpdateError',)): 1,
    ('extend/l4d_stats/output_rank_timing.inc', 'StatsPrintToConsolePhrase', ('L4DStats_MotdUpdateFailed',)): 1,
    ('extend/l4d_stats/output_rank_timing.inc', 'StatsPrintToConsolePhrase', ('L4DStats_MotdUpdateSuccess',)): 1,
    ('extend/rpg.sp', 'PrintToConsole', ('melee:%d blood:%d glow:%d hat:%d skin:%d recoil:%d',)): 1,
    ('extend/rpg.sp', 'PrintToConsole', ('valid:%d uesbuy:%d',)): 1,
    ('extend/rpg.sp', 'ReplyToCommand', ('[RPGGlow] Usage: sm_rpgglowdebug <player>',)): 1,
    ('extend/rpg.sp', 'ReplyToCommand', ('[RPGGlow] can_basic=%d can_gold=%d can_rainbow=%d cfg=\\"%s\\" mp_gamemode=\\"%s\\"',)): 1,
    ('extend/rpg.sp', 'ReplyToCommand', ('[RPGGlow] invalid human target.',)): 1,
    ('extend/rpg.sp', 'ReplyToCommand', ('[RPGGlow] l4d_stats=%d cache_ready=%d score_ready=%d score=%d rank=%d top1=%d root=%d',)): 1,
    ('extend/rpg.sp', 'ReplyToCommand', ('[RPGGlow] target=%N glow=%d allow_glow=%d pending_retry=%d',)): 1,
    ('extend/rpg.sp', 'ReplyToCommand', ('{lightgreen}错误index',)): 2,
    ('extend/rpg.sp', 'ReplyToCommand', ('{lightgreen}错误参数，使用方式为!setch \\"你想要的称号名字\\"',)): 1,
    ('extend/rpg.sp', 'ReplyToCommand', ('{lightgreen}错误名字长度',)): 1,
    ('extend/rpg.sp', 'ReplyToCommand', ('你得积分小于50w，不能取消自定义称号',)): 1,
    ('extend/rpg.sp', 'ReplyToCommand', ('你得积分小于50w，不能自定义称号',)): 1,
    ('extend/rygive.sp', 'CPrintToChat', ('{default}[{green}RYGive{default}] 当前实体数量过高 {olive}%d/%d{default}，已跳过 {olive}%s{default}。',)): 1,
    ('extend/rygive.sp', 'CPrintToChat', ('{default}[{green}RYGive{default}] 本回合刷东西次数已达上限 {olive}%d{default} 次。',)): 1,
    ('extend/rygive.sp', 'ReplyToCommand', ('调试模式已关闭.',)): 1,
    ('extend/rygive.sp', 'ReplyToCommand', ('调试模式已开启.',)): 1,
    ('extend/sbpp_checker.sp', 'CReplyToCommand', ("{green}[SourceBans++]{default} Look for %N's ban results in console.",)): 1,
    ('extend/sbpp_checker.sp', 'CReplyToCommand', ("{green}[SourceBans++]{default} Look for %N's comm results in console.",)): 1,
    ('extend/sbpp_checker.sp', 'ReplyToCommand', ("Error: Could not find a target matching '%s'.",)): 2,
    ('extend/sbpp_checker.sp', 'ReplyToCommand', ("Error: Could not retrieve %N's steam id.",)): 2,
    ('extend/sbpp_checker.sp', 'ReplyToCommand', ('Error: Database not ready.',)): 2,
    ('extend/sbpp_checker.sp', 'ReplyToCommand', ('[SourceBans++] Note: if you are using this command through an rcon tool, you will not see results.',)): 2,
    ('extend/sbpp_comms.sp', 'CReplyToCommand', ('%sUsage: %s <#userid|name> %s', '[time|0] [reason]', '[reason]')): 1,
    ('extend/sbpp_comms.sp', 'CReplyToCommand', ('%sUsage: %s <#userid|name> [reason]',)): 1,
    ('extend/sbpp_main.sp', 'ReplyToCommand', ('%sUsage: sm_addban <time> <steamid> [reason]',)): 2,
    ('extend/sbpp_main.sp', 'ReplyToCommand', ('%sUsage: sm_ban <#userid|name> <time|0> [reason]',)): 1,
    ('extend/sbpp_main.sp', 'ReplyToCommand', ('%sUsage: sm_banip <ip|#userid|name> <time> [reason]',)): 1,
    ('extend/sbpp_main.sp', 'ReplyToCommand', ('%sUsage: sm_unban <steamid|ip> [reason]',)): 1,
    ('extend/sbpp_main.sp', 'ReplyToCommand', ('You do not have Perm Ban Permission',)): 3,
    ('extend/updater.sp', 'ReplyToCommand', ('Last update check was %.1f minutes ago.',)): 1,
    ('extend/updater.sp', 'ReplyToCommand', ('Plugins being monitored for updates:',)): 1,
    ('extend/updater.sp', 'ReplyToCommand', ('[Updater] -- Status Begin --',)): 1,
    ('extend/updater.sp', 'ReplyToCommand', ('[Updater] --- Status End ---',)): 1,
    ('extend/updater.sp', 'ReplyToCommand', ('[Updater] Checking for updates.',)): 1,
    ('extend/updater.sp', 'ReplyToCommand', ('[Updater] Force-checking for updates.',)): 1,
    ('extend/updater.sp', 'ReplyToCommand', ('[Updater] Updates can only be checked once per hour. %.1f minutes remaining.',)): 1,
    ('extend/veterans.sp', 'ReplyToCommand', ('Usage: !sm_veterans_exclude <steamid1> <steamid2> ...',)): 1,
    ('extend/veterans.sp', 'ReplyToCommand', ('Usage: !sm_veterans_include <steamid1> <steamid2> ...',)): 1,
    ('fixes/command_buffer.sp', 'ReplyToCommand', ('%d out of %d cvars are wrong.',)): 1,
    ('fixes/firebulletsfix.sp', 'PrintToConsoleAll', ('[FireBullets Fix] New Weapon_ShootPosition: %.2f, %.2f, %.2f',)): 1,
    ('fixes/firebulletsfix.sp', 'PrintToConsoleAll', ('[FireBullets Fix] Old Weapon_ShootPosition: %.2f, %.2f, %.2f',)): 1,
    ('fixes/l4d2_blackscreen_fix.sp', 'ReplyToCommand', ("No config '%s' was found.",)): 1,
    ('fixes/l4d2_lagcomp_manager.sp', 'ReplyToCommand', ('[%s] The lagcomp array should have been printed to the server console!',)): 1,
    ('fixes/sv_consistency_fix.sp', 'PrintToConsole', ('/| --> Welcome to %s <--',)): 2,
    ('fixes/sv_consistency_fix.sp', 'PrintToConsole', ("| Don't be a filthy Cheater.",)): 1,
    ('fixes/sv_consistency_fix.sp', 'PrintToConsole', ("| Enjoy your Stay, or don't.",)): 1,
    ('fixes/sv_consistency_fix.sp', 'PrintToConsole', ('| Your Sound Files have been checked.',)): 1,
    ('fixes/sv_consistency_fix.sp', 'ReplyToCommand', ('Started checking the consistency of files for all players!',)): 1,
    ('fixes/sv_consistency_fix.sp', 'ReplyToCommand', ('Started checking the consistency of files for the player %N (%d)',)): 1,
    ('include/l4d2_scripted_hud_kill_feed.inc', 'PrintToConsole', ('l4d2_scripted_hud_kill_feed_blink/background : %b / %b',)): 1,
    ('include/l4d2_scripted_hud_kill_feed.inc', 'PrintToConsole', ('l4d2_scripted_hud_kill_feed_disable_standard_message : %b (%s)', 'true', 'false')): 1,
    ('include/l4d2_scripted_hud_kill_feed.inc', 'PrintToConsole', ('l4d2_scripted_hud_kill_feed_enabled_clients : %i',)): 1,
    ('include/l4d2_scripted_hud_kill_feed.inc', 'PrintToConsole', ('l4d2_scripted_hud_kill_feed_lines : %i',)): 1,
    ('include/l4d2_scripted_hud_kill_feed.inc', 'PrintToConsole', ('l4d2_scripted_hud_kill_feed_notice_time : %.2f',)): 1,
    ('include/l4d2_scripted_hud_kill_feed.inc', 'PrintToConsole', ('l4d2_scripted_hud_kill_feed_text_align/team : %i / %i',)): 1,
    ('include/l4d2_scripted_hud_kill_feed.inc', 'PrintToConsole', ('l4d2_scripted_hud_kill_feed_width/height : %.3f / %.3f',)): 1,
    ('include/l4d2_scripted_hud_kill_feed.inc', 'PrintToConsole', ('l4d2_scripted_hud_kill_feed_x/y : %.3f / %.3f',)): 1,
    ('include/localizer.inc', 'ReplyToCommand', ('%s | Install mode: %s | API Version: %s',)): 1,
    ('l4d2_lobby_match_manager.sp', 'ReplyToCommand', ('sm_lobby_set sCookie bAllowLobbyConnectOnly bHostingLobby bUpdateGameType',)): 1,
    ('l4d2_lobby_match_manager.sp', 'ReplyToCommand', ('state = %s, unreserveType = %i, players = %i, maxLobbySlots = %i, reservationMode = %s, reservationMaxSlots = %i, configuredPlayerSlots = %i, reservationObserved = %i, sv_hosting_lobby = %i, sv_allow_lobby_connect_only = %i, cookie = %s',)): 1,
    ('l4d2_map_vote.sp', 'ReplyToCommand', ('Save to file succeeded: %s',)): 1,
    ('l4d2_map_vote.sp', 'ReplyToCommand', ('sm_missions_export <file>',)): 1,
    ('l4d2_map_vote.sp', 'ReplyToCommand', ('已刷新 VPK 与战役列表。',)): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] Reloaded %s.', 'successfully', 'with no valid config')): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] Requested nav cache clear for the next nav load.',)): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] active=%d enabled=%d config=%d variant=\\"%s\\"',)): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] current_file_read_success=%d current_status=\\"%s\\"',)): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] last_map=\\"%s\\" last_variant=\\"%s\\" last_stripper=\\"%s\\"',)): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] last_original=\\"%s\\" last_replacement=\\"%s\\"',)): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] last_status=\\"%s\\"',)): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] map=\\"%s\\" configured=%d exists=%d replacement=\\"%s\\"',)): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] redirects=%d missing_files=%d last_matches_current=%d last_redirect=%d last_file_read_success=%d',)): 1,
    ('l4d2_nav_variant.sp', 'ReplyToCommand', ('[NavVariant] stripper=\\"%s\\" required=\\"%s\\"',)): 1,
    ('l4d2lib/mapinfo.sp', 'ReplyToCommand', ('%s has been added to %s.',)): 1,
    ('l4d2lib/mapinfo.sp', 'ReplyToCommand', ('Move a few feet from the medkits and enter this command again to set the start_dist for this point',)): 1,
    ('l4d2lib/mapinfo.sp', 'ReplyToCommand', ('Move to the farthest point in the saferoom and enter this command again to set start_extra_dist for this point',)): 1,
    ('l4d2lib/mapinfo.sp', 'ReplyToCommand', ('Move to the farthest point in the saferoom and enter this command again to set the end_dist for this point',)): 1,
    ('l4d2lib/mapinfo.sp', 'ReplyToCommand', ('Move to the location of the medkits, then enter the point type (start_point or end_point)',)): 1,
    ('l4d2lib/mapinfo.sp', 'ReplyToCommand', ('Please enter the location type: start_point, end_point',)): 1,
    ('l4d2lib/mapinfo.sp', 'ReplyToCommand', ('This command saves your current position, so it can only be used in-game.',)): 1,
    ('l4d2lib/mapinfo.sp', 'ReplyToCommand', ('mapinfo.txt has been updated!',)): 1,
    ('l4dd/l4dd_forwards.sp', 'ReplyToCommand', ('%3d %36s> %43s (%s)', 'FORCED ANIM', 'FORCED DETOUR')): 1,
    ('l4dd/l4dd_forwards.sp', 'ReplyToCommand', ('%3d %36s> %43s (%s)', 'THIS_PLUGIN_TEST')): 1,
    ('left4dhooks.sp', 'ReplyToCommand', ('[Left4DHooks: Detours reloaded in %f seconds.',)): 1,
    ('left4dhooks_test.sp', 'PrintToChatAll', ('DETON A (%0.0f %0.0f %0.0f)',)): 1,
    ('left4dhooks_test.sp', 'PrintToChatAll', ('DETON B (%0.0f %0.0f %0.0f)',)): 1,
    ('left4dhooks_test.sp', 'PrintToChatAll', ('Trace (%0.0f %0.0f %0.0f)',)): 1,
    ('left4dhooks_test.sp', 'ReplyToCommand', ('[Left4DHooks] Forwards MAX_CALLS increased to %d',)): 1,
    ('left4dhooks_test.sp', 'ReplyToCommand', ('[Left4DHooks] Forwards triggered %d/%d',)): 1,
    ('map_changer.sp', 'ReplyToCommand', ('{default}!setnext/sm_setnext <{olive}第一章节地图代码{default}>.',)): 1,
    ('map_changer.sp', 'ReplyToCommand', ('当前地图非终局地图.',)): 1,
    ('map_changer.sp', 'ReplyToCommand', ('无效的地图名.',)): 1,
    ('optional/AnneHappy/SI_Target_limit.sp', 'ReplyToCommand', ('  %N: targeted=%d limit=%d%s%s%s', ' [leader]', '', ' [rushman]', '', ' [incap]', '')): 1,
    ('optional/AnneHappy/SI_Target_limit.sp', 'ReplyToCommand', ('  SI %N (class %d%s): victim=%s', '*', '')): 1,
    ('optional/AnneHappy/SI_Target_limit.sp', 'ReplyToCommand', ('[SI_Target_limit] enable=%d active=%d budget=%d mobile=%d base=%d pushed=%d rushman=%d scope=%d leader=%d',)): 1,
    ('optional/AnneHappy/ai_boomer_2.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：%N 当前目标：%N，二次检测通过，强制被喷',)): 1,
    ('optional/AnneHappy/ai_boomer_2.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：%N 的下一个目标是：%N',)): 1,
    ('optional/AnneHappy/ai_boomer_2.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：%N 第一个目标是：%N 二次检测通过，强制被喷',)): 1,
    ('optional/AnneHappy/ai_boomer_2.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：下一个目标是：%N，角度：%.2f°，检测帧数：%d',)): 1,
    ('optional/AnneHappy/ai_boomer_2.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：开启强制被喷：目标：%N，强制被喷',)): 1,
    ('optional/AnneHappy/ai_boomer_2.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：目标：%N 二次检测帧：%d，被喷：%b，是否通过：%b',)): 1,
    ('optional/AnneHappy/ai_boomer_2.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：目标：%N 已在喷吐状态，切下一个',)): 1,
    ('optional/AnneHappy/ai_boomer_3.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：%N 当前目标：%N，二次检测通过，强制被喷',)): 1,
    ('optional/AnneHappy/ai_boomer_3.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：%N 第一个目标是：%N 二次检测通过，强制被喷',)): 1,
    ('optional/AnneHappy/ai_boomer_3.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：下一个目标是：%N，角度：%.2f°，检测帧数：%d',)): 1,
    ('optional/AnneHappy/ai_boomer_3.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：开启强制被喷：目标：%N，强制被喷',)): 1,
    ('optional/AnneHappy/ai_boomer_3.sp', 'PrintToConsoleAll', ('[Ai-Boomer]：目标：%N 已在喷吐状态，切下一个',)): 1,
    ('optional/AnneHappy/ai_charger3/stocks.inc', 'PrintToConsoleAll', ('\\n===== PathSegment Info =====',)): 1,
    ('optional/AnneHappy/ai_charger3/stocks.inc', 'PrintToConsoleAll', ('\\tDistFromStart: %f',)): 1,
    ('optional/AnneHappy/ai_charger3/stocks.inc', 'PrintToConsoleAll', ('\\tForward: (%f, %f, %f)',)): 1,
    ('optional/AnneHappy/ai_charger3/stocks.inc', 'PrintToConsoleAll', ('\\tGoal Pos: (%f, %f, %f)',)): 1,
    ('optional/AnneHappy/ai_charger3/stocks.inc', 'PrintToConsoleAll', ('\\tLength: %f',)): 1,
    ('optional/AnneHappy/ai_charger3/stocks.inc', 'PrintToConsoleAll', ('\\tNavArea: 0x%X',)): 1,
    ('optional/AnneHappy/ai_charger3/stocks.inc', 'PrintToConsoleAll', ('\\tNavTraverseType: %d',)): 1,
    ('optional/AnneHappy/ai_charger3/stocks.inc', 'PrintToConsoleAll', ('\\tSegmentType: %d',)): 1,
    ('optional/AnneHappy/ai_charger3/stocks.inc', 'PrintToConsoleAll', ('\\tthis pointer: 0x%X',)): 1,
    ('optional/AnneHappy/ai_hunter_2.sp', 'PrintToConsoleAll', ('[Ai-Hunter] 与目标 %N 距离 %d, 高差 %.1f, 选择侧飞',)): 1,
    ('optional/AnneHappy/ai_hunter_2.sp', 'PrintToConsoleAll', ('[Ai-Hunter] 前方 %.1f 处检测到墙体，改为侧飞',)): 1,
    ('optional/AnneHappy/ai_hunter_2.sp', 'PrintToConsoleAll', ('[Ai-Hunter] 反解仰角 %.1f° 超限，回退旧逻辑',)): 1,
    ('optional/AnneHappy/ai_hunter_2.sp', 'PrintToConsoleAll', ('[Ai-Hunter] 反解起扑(%s) 目标 %N 飞行 %.2fs k=%.2f 侧偏 %.1f', 'flat', '3d')): 1,
    ('optional/AnneHappy/ai_hunter_2.sp', 'PrintToConsoleAll', ('[Ai-Hunter] 最终侧飞角度: %d°',)): 1,
    ('optional/AnneHappy/ai_jockey_2.sp', 'PrintToConsoleAll', ('[Ai-Jockey]：目前概率：%d，Jockey 向后跳',)): 1,
    ('optional/AnneHappy/ai_jockey_2.sp', 'PrintToConsoleAll', ('[Ai-Jockey]：目前概率：%d，Jockey 高跳，角度：%.2f',)): 1,
    ('optional/AnneHappy/ai_jockey_2.sp', 'PrintToConsoleAll', ('[Ai-Jockey]：目前概率：%d，冻结 Jockey：%.2f 秒，时间戳：%.2f',)): 1,
    ('optional/AnneHappy/ai_jockey_2.sp', 'PrintToConsoleAll', ('[Ai-Jockey]：目标正在看着 Jockey，随机角度：%.2f %.2f %.2f',)): 1,
    ('optional/AnneHappy/ai_jockey_2.sp', 'PrintToConsoleAll', ('[Ai-Jockey]：目标没有看着 Jockey，对着目标开始普通连跳',)): 1,
    ('optional/AnneHappy/ai_jockey_2.sp', 'PrintToConsoleAll', ('[Ai-Jockey]：目标没有看着生还者，直接进行攻击',)): 1,
    ('optional/AnneHappy/ai_jockey_2.sp', 'PrintToConsoleAll', ('[Ai-Jockey]：目标：%N 正在推的 cd 内，直接进行攻击',)): 1,
    ('optional/AnneHappy/ai_jockey_2.sp', 'PrintToConsoleAll', ('[Ai-Jockey]：获取到的概率在 g_hBackVision 之内，jockey 在空中允许向后看',)): 1,
    ('optional/AnneHappy/ai_jockey_2.sp', 'PrintToConsoleAll', ('[Ai-Jockey]：解冻 Jockey，时间戳：%.2f',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：SneakTank关闭，已到tank压制时间，关闭消耗，最小扔石头距离改为250，最大改为500',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：SneakTank开启，Tank将在特感刷新前%f秒消耗， 当前特感生成时间为%f秒后',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：SneakTank开启，未到tank压制时间，开启消耗，最小扔石头距离改为400，最大改为2000',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：Tank 坐标：[%.2f, %.2f, %.2f]，梯子：%d 坐标：[%.2f, %.2f, %.2f]，距离：%.2f',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：【当前坦克血量：%d 或 距离：%.2f 或 被喷：%d 或 当前特感：%d】 -> 不满足要求，强制压制',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：函数内重置当前坦克行为',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：函数找到的消耗位：%.2f %.2f %.2f',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：刷新坦克，客户端索引：%d，当前坦克目标：%d（%N），第一次创建时钟查看是否可以消耗',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：射线找到的消耗位：%.2f %.2f %.2f',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前位置：%.2f %.2f，记录位置：%.2f %.2f，没有卡住，复制向量',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前坦克可以消耗，当前生还者进度：%d',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前坦克在前往消耗位置的过程中卡住，重置消耗位',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前坦克在攻击目标的过程中卡住，选择新的攻击目标：%N，强制攻击',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前坦克走出函数消耗位，重新进入',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前坦克走出射线消耗位，重新进入',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前消耗位不可直视任何玩家，选择新的消耗位',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前消耗位可视玩家，且距离小于：%d，重新找位',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前生还者进度：%d，大于限制进度：%d，控制坦克强制压制',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：控制当前坦克去往函数的消耗位',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：控制当前坦克去往射线的消耗位',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('[Ai-Tank]：梯子：%d 坐标：[%.2f, %.2f, %.2f]',)): 1,
    ('optional/AnneHappy/ai_tank_2.sp', 'PrintToConsoleAll', ('梯子检测',)): 1,
    ('optional/AnneHappy/ai_tank_new.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前克卡住，重新执行找位，位置：%.2f，%.2f，%.2f',)): 1,
    ('optional/AnneHappy/ai_tank_new.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前克进入到了消耗范围中，半径：%d',)): 1,
    ('optional/AnneHappy/ai_tank_new.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前消耗位置无法直视生还，新位置：%.2f，%.2f，%.2f，距离：%.2f，是否在生还路程前？%b',)): 1,
    ('optional/AnneHappy/ai_tank_new.sp', 'PrintToConsoleAll', ('[Ai-Tank]：当前视线不可直接可视生还人数：%d',)): 1,
    ('optional/AnneHappy/ai_tank_new.sp', 'PrintToConsoleAll', ('[Ai-Tank]：重置当前克行为',)): 1,
    ('optional/AnneHappy/anne_navgraph_export.sp', 'ReplyToCommand', ('[NavGraph] 已导出 %d 个区域 / %d 条边 / %d 个实体，耗时 %.0fms -> %s',)): 1,
    ('optional/AnneHappy/anne_navgraph_export.sp', 'ReplyToCommand', ('[NavGraph] 当前地图没有 Nav 区域，无法导出',)): 1,
    ('optional/AnneHappy/anne_navgraph_export.sp', 'ReplyToCommand', ('[NavGraph] 无法写入 %s',)): 1,
    ('optional/AnneHappy/anne_navgraph_export.sp', 'ReplyToCommand', ('[NavGraph] 无法创建目录 %s',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] l4d_stats native 不可用，暂时无法计算 PPM。',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 已切换为自动难度。',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 已切换为自动难度，将从下一回合开始生效；当前回合难度不变。',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 已固定难度为 %d(%s)',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 已固定难度为 %d(%s)，将从下一回合开始生效；当前回合难度不变。',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 已重新读取配置并应用当前难度 %d，应用 %d 个 cvar。',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 应用固定难度失败，当前回合不会锁定新难度；请检查动态难度配置和日志。档位=%d。',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 当前没有可用的真人生还者 l4d_stats 数据。',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 当前还没有定档，无法重载应用。',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 重载当前难度 %d 失败，未确认新的 cvar 状态；请检查日志。',)): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('[AnneHappyAI] 难度=%d(%s) 平均PPM=%.2f 积分=%d 时间=%d分钟 人数=%d 季度样本=%d 总榜回退=%d 阈值=%s %.2f/%.2f/%.2f/%.2f 锁定=%s 固定=%d', '是', '否')): 1,
    ('optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp', 'ReplyToCommand', ('用法: sm_aidiff <0-6>，0=自动，1=简单，2=普通，3=困难，4=专家，5=极限，6=音理',)): 1,
    ('optional/AnneHappy/infected_control.sp', 'PrintToConsoleAll', ('[IC] %s',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  (weights: dist=%.2f, hght=%.2f, flow=%.2f, disp=%.2f)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  Dispersion Score: %.1f (penK: %.2f, kernelSum: %.2f)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  Distance Score: %.1f (sweet: %.1f, width: %.1f)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  Extra Penalty: %.1f (behind=%.1f lowHeight=%.1f footZ=%.1f drop=%.1f steps=%d x%.1f)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  Flow Score: %.1f (delta: %d)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  Flow Score: base=%.1f, penalty=%.1f -> %.1f (delta: %d)%s', ' [mapped]')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  Height Score: %.1f (refZ: %.1f, candZ: %.1f, delta: %.1f)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  High Bonus: %.1f (rise=%.1f steps=%d dropQ=%.2f factor=%.2f)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  SCORE FILTER: FAIL (raw badflow after height penalty)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('  TOTAL SCORE: %.1f',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('--- Score Breakdown (as Smoker) ---',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('=== RESULT: %s ===', 'CAN SPAWN', 'CANNOT SPAWN')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('=== [IC] Nav Spawn Test ===',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('=== [IC] NavPeek ===',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('NavID: %d | Index: %d',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('Test Pos: (%.1f, %.1f, %.1f)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('[1] Cooldown Check: %s', 'PASS', 'FAIL (on cooldown)')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('[2] Flags Check: %s | Flags: %s', 'PASS', 'FAIL', '(none)')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('[3] Flow Check: %s | Flow: %.1f / %.1f (%d%%)%s', 'PASS', 'FAIL (invalid flow)', ' [mapped]', '')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('[4] Distance Check: %s | Eye: %.1f | Feet: %.1f | Range: %.1f-%.1f', 'PASS', 'FAIL')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('[5] Position Check: %s | Cand: %d%% | Sur: %d%% | Delta: %d%%', 'PASS', 'FAIL (behind/underfoot)')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('[6] Dispersion Check: %s | sepRadius=%.1f kernelRadius=%.1f penK=%.2f', 'PASS', 'FAIL')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('[7] Stuck Check: %s', 'PASS', 'FAIL (will stuck)')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('[8] Visibility Check: %s', 'PASS', 'FAIL (visible)')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('[9] Path Check: %s | Penalty: %.1f', 'PASS', 'FAIL (no path)')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('areaZ(core/min/max) = %.1f / %.1f / %.1f',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('bucketZ[min..max] = [%.1f .. %.1f]',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('flags = %s', '(none)')): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('flow = %.1f / %.1f  -> bucket(computed) = %d',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('flow = (invalid) -> bucket(computed) = N/A',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('navid = %d, index = %d',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('pos = (%.1f, %.1f, %.1f)',)): 1,
    ('optional/AnneHappy/infected_control/nav_debug.inc', 'PrintToConsole', ('progress(assigned) = %d',)): 1,
    ('optional/AnneHappy/infected_control/spawn_perf_config.inc', 'ReplyToCommand', ('  渐进式采样: %s', '开启', '关闭')): 1,
    ('optional/AnneHappy/infected_control/spawn_perf_config.inc', 'ReplyToCommand', ('  自适应桶窗口: %s', '开启', '关闭')): 1,
    ('optional/AnneHappy/infected_control/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 已切换刷点性能模式为: %s',)): 1,
    ('optional/AnneHappy/infected_control/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 已输出刷点性能统计到服务器日志',)): 1,
    ('optional/AnneHappy/infected_control/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 已重置刷点性能统计',)): 1,
    ('optional/AnneHappy/infected_control/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 当前刷点性能模式: %s (%d)',)): 1,
    ('optional/AnneHappy/infected_control/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 错误：模式必须是 0-2 (0=平衡, 1=快速, 2=质量)',)): 1,
    ('optional/AnneHappy/infected_control26-07.sp', 'PrintToConsoleAll', ('[IC] %s',)): 1,
    ('optional/AnneHappy/infected_control26-07.sp', 'ReplyToCommand', ('  Anti-Bait: %s', '拦截中', '放行')): 1,
    ('optional/AnneHappy/infected_control26-07.sp', 'ReplyToCommand', ('  已用时: %.1f秒',)): 1,
    ('optional/AnneHappy/infected_control26-07.sp', 'ReplyToCommand', ('  波序号: %d',)): 1,
    ('optional/AnneHappy/infected_control26-07.sp', 'ReplyToCommand', ('  特感: %d/%d',)): 1,
    ('optional/AnneHappy/infected_control26-07.sp', 'ReplyToCommand', ('[IC] Rebuilt Nav bucket cache (forced, old cache deleted).',)): 1,
    ('optional/AnneHappy/infected_control26-07.sp', 'ReplyToCommand', ('[IC] 刷特系统尚未启动',)): 1,
    ('optional/AnneHappy/infected_control26-07.sp', 'ReplyToCommand', ('[IC] 波决策器状态: %s',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('  (weights: dist=%.2f, hght=%.2f, flow=%.2f, disp=%.2f)',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('  Dispersion Score: %.1f -> %.1f (penK: %.2f, sector: %d/%d, pref: %d)',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('  Distance Score: %.1f (sweet: %.1f, width: %.1f)',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('  Extra Penalty: %.1f',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('  Flow Score: %.1f (delta: %d)',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('  Flow Score: base=%.1f, penalty=%.1f -> %.1f (delta: %d)%s', ' [mapped]')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('  Height Score: %.1f (refZ: %.1f, candZ: %.1f, delta: %.1f)',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('  SCORE FILTER: FAIL (raw badflow after height penalty)',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('  TOTAL SCORE: %.1f',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('--- Score Breakdown (as Smoker) ---',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('=== RESULT: %s ===', 'CAN SPAWN', 'CANNOT SPAWN')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('=== [IC] Nav Spawn Test ===',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('=== [IC] NavPeek ===',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('NavID: %d | Index: %d',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('Test Pos: (%.1f, %.1f, %.1f)',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('[1] Cooldown Check: %s', 'PASS', 'FAIL (on cooldown)')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('[2] Flags Check: %s | Flags: %s', 'PASS', 'FAIL', '(none)')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('[3] Flow Check: %s | Flow: %.1f / %.1f (%d%%)%s', 'PASS', 'FAIL (invalid flow)', ' [mapped]', '')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('[4] Distance Check: %s | Eye: %.1f | Feet: %.1f | Range: %.1f-%.1f', 'PASS', 'FAIL')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('[5] Position Check: %s | Cand: %d%% | Sur: %d%% | Delta: %d%%', 'PASS', 'FAIL (behind/underfoot)')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('[6] Dispersion Check: %s | Min Sep: %s ', 'PASS', 'FAIL', 'OK', 'FAIL')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('[7] Stuck Check: %s', 'PASS', 'FAIL (will stuck)')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('[8] Visibility Check: %s', 'PASS', 'FAIL (visible)')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('[9] Path Check: %s | Penalty: %.1f', 'PASS', 'FAIL (no path)')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('areaZ(core/min/max) = %.1f / %.1f / %.1f',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('bucket(assigned) = %d',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('bucketZ[min..max] = [%.1f .. %.1f]',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('flags = %s', '(none)')): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('flow = %.1f / %.1f  -> bucket(computed) = %d',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('flow = (invalid) -> bucket(computed) = N/A',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('navid = %d, index = %d',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'PrintToConsole', ('pos = (%.1f, %.1f, %.1f)',)): 1,
    ('optional/AnneHappy/infected_control26-07/nav_debug.inc', 'ReplyToCommand', ('[IC] Nav 调试命令未编译；需要时请用 DEBUG_NAV 重新编译。',)): 2,
    ('optional/AnneHappy/infected_control26-07/spawn_perf_config.inc', 'ReplyToCommand', ('  早期距离过滤: %s', '开启', '关闭')): 1,
    ('optional/AnneHappy/infected_control26-07/spawn_perf_config.inc', 'ReplyToCommand', ('  渐进式采样: %s', '开启', '关闭')): 1,
    ('optional/AnneHappy/infected_control26-07/spawn_perf_config.inc', 'ReplyToCommand', ('  自适应桶窗口: %s', '开启', '关闭')): 1,
    ('optional/AnneHappy/infected_control26-07/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 已切换刷点性能模式为: %s',)): 1,
    ('optional/AnneHappy/infected_control26-07/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 已输出刷点性能统计到服务器日志',)): 1,
    ('optional/AnneHappy/infected_control26-07/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 已重置刷点性能统计',)): 1,
    ('optional/AnneHappy/infected_control26-07/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 当前刷点性能模式: %s (%d)',)): 1,
    ('optional/AnneHappy/infected_control26-07/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 错误：模式必须是 0-2 (0=平衡, 1=快速, 2=质量)',)): 1,
    ('optional/AnneHappy/infected_control26-08.sp', 'PrintToConsoleAll', ('[IC] %s',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  (weights: dist=%.2f, hght=%.2f, flow=%.2f, disp=%.2f)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  Dispersion Score: %.1f (penK: %.2f, kernelSum: %.2f)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  Distance Score: %.1f (sweet: %.1f, width: %.1f)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  Extra Penalty: %.1f (behind=%.1f lowHeight=%.1f footZ=%.1f drop=%.1f steps=%d x%.1f)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  Flow Score: %.1f (delta: %d)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  Flow Score: base=%.1f, penalty=%.1f -> %.1f (delta: %d)%s', ' [mapped]')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  Height Score: %.1f (refZ: %.1f, candZ: %.1f, delta: %.1f)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  High Bonus: %.1f (rise=%.1f steps=%d dropQ=%.2f factor=%.2f)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  SCORE FILTER: FAIL (raw badflow after height penalty)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('  TOTAL SCORE: %.1f',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('--- Score Breakdown (as Smoker) ---',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('=== RESULT: %s ===', 'CAN SPAWN', 'CANNOT SPAWN')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('=== [IC] Nav Spawn Test ===',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('=== [IC] NavPeek ===',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('NavID: %d | Index: %d',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('Test Pos: (%.1f, %.1f, %.1f)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('[1] Cooldown Check: %s', 'PASS', 'FAIL (on cooldown)')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('[2] Flags Check: %s | Flags: %s', 'PASS', 'FAIL', '(none)')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('[3] Flow Check: %s | Flow: %.1f / %.1f (%d%%)%s', 'PASS', 'FAIL (invalid flow)', ' [mapped]', '')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('[4] Distance Check: %s | Eye: %.1f | Feet: %.1f | Range: %.1f-%.1f', 'PASS', 'FAIL')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('[5] Position Check: %s | Cand: %d%% | Sur: %d%% | Delta: %d%%', 'PASS', 'FAIL (behind/underfoot)')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('[6] Dispersion Check: %s | sepRadius=%.1f kernelRadius=%.1f penK=%.2f', 'PASS', 'FAIL')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('[7] Stuck Check: %s', 'PASS', 'FAIL (will stuck)')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('[8] Visibility Check: %s', 'PASS', 'FAIL (visible)')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('[9] Path Check: %s | Penalty: %.1f', 'PASS', 'FAIL (no path)')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('areaZ(core/min/max) = %.1f / %.1f / %.1f',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('bucketZ[min..max] = [%.1f .. %.1f]',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('flags = %s', '(none)')): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('flow = %.1f / %.1f  -> bucket(computed) = %d',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('flow = (invalid) -> bucket(computed) = N/A',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('navid = %d, index = %d',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('pos = (%.1f, %.1f, %.1f)',)): 1,
    ('optional/AnneHappy/infected_control26-08/nav_debug.inc', 'PrintToConsole', ('progress(assigned) = %d',)): 1,
    ('optional/AnneHappy/infected_control26-08/spawn_perf_config.inc', 'ReplyToCommand', ('  渐进式采样: %s', '开启', '关闭')): 1,
    ('optional/AnneHappy/infected_control26-08/spawn_perf_config.inc', 'ReplyToCommand', ('  自适应桶窗口: %s', '开启', '关闭')): 1,
    ('optional/AnneHappy/infected_control26-08/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 已切换刷点性能模式为: %s',)): 1,
    ('optional/AnneHappy/infected_control26-08/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 已输出刷点性能统计到服务器日志',)): 1,
    ('optional/AnneHappy/infected_control26-08/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 已重置刷点性能统计',)): 1,
    ('optional/AnneHappy/infected_control26-08/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 当前刷点性能模式: %s (%d)',)): 1,
    ('optional/AnneHappy/infected_control26-08/spawn_perf_config.inc', 'ReplyToCommand', ('[IC] 错误：模式必须是 0-2 (0=平衡, 1=快速, 2=质量)',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('=== Ladder Boost Debug ===',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Cooldown: %.1fs',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Debug mode: %d',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Detection: %s', 'threat+ray', 'fov+ray')): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Legacy AI boost: %s', 'on', 'off')): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Legacy PZ boost: ignored (AI only)',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Legacy multiplier: %.1fx',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Realtime speed hook: ignored (AI uses timer)',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('SI %s%s: ladder=%s, boosted=%s, speed=%.2f, mult=%.1f, threats=%s, cooldown=%.1fs%s', '[AI]', '[PZ]', 'yes', 'no', 'yes', 'no', 'yes', 'no', ', tank', '')): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Sight boost: %s', 'on', 'off')): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Sight multiplier: %.1fx',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Survivor %s: threats=%s', 'yes', 'no')): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('Tank boost: %s', 'on', 'off')): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'PrintToConsole', ('\\n=== Player State ===',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'ReplyToCommand', ('  - %s (%.1fx速度)',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'ReplyToCommand', ('[梯子加速] 当前有 %d 个特感获得了爬梯加速',)): 1,
    ('optional/AnneHappy/l4d2_ai_ladder_boost.sp', 'ReplyToCommand', ('[梯子加速] 有 %d 个特感在冷却期',)): 1,
    ('optional/AnneHappy/l4d2_anne_thirdperson_fix.sp', 'PrintToChat', ('[AnneThirdperson] Survivors can use this while alive.',)): 1,
    ('optional/AnneHappy/l4d2_anne_thirdperson_fix.sp', 'PrintToChat', ('[AnneThirdperson] Thirdperson %s.', 'ON', 'OFF')): 1,
    ('optional/AnneHappy/l4d2_anne_thirdperson_fix.sp', 'PrintToChat', ('[AnneThirdperson] Thirdperson already %s.', 'ON', 'OFF')): 1,
    ('optional/AnneHappy/l4d2_anne_thirdperson_fix.sp', 'PrintToChat', ('[AnneThirdperson] Thirdperson is not enabled in this config.',)): 1,
    ('optional/AnneHappy/l4d2_anne_thirdperson_fix.sp', 'ReplyToCommand', ('[AnneThirdperson] active=%d commands=%d spoof_ready=%d thirdperson_clients=%d enabled=%d actual_mp_gamemode=\\"%s\\" fake=\\"%s\\"',)): 1,
    ('optional/AnneHappy/l4d2_anne_thirdperson_fix.sp', 'ReplyToCommand', ('[AnneThirdperson] ready_cfg=\\"%s\\" cfg_names=\\"%s\\"',)): 1,
    ('optional/AnneHappy/l4d2_dirspawn.sp', 'CPrintToChatAll', ('{default}[{green}DirSpawn{default}]  \\\n    {green}Relax{default}[{teamcolor}%d{default}..{teamcolor}%d{default}] ｜  \\\n    {green}锁节奏{default}={teamcolor}%d{default} ｜  \\\n    {green}首刷{default}[{teamcolor}%d{default}..{teamcolor}%d{default}]',)): 1,
    ('optional/AnneHappy/l4d2_dirspawn.sp', 'CPrintToChatAll', ('{default}[{green}DirSpawn{default}]  \\\n    {green}导演刷特{default}：  \\\n    {green}总数{default}={teamcolor}%d{default} ｜  \\\n    {green}间隔{default}={teamcolor}%d{default}秒 ｜  \\\n    {green}坦克并存{default}={teamcolor}%d{default}',)): 1,
    ('optional/AnneHappy/l4d2_dirspawn.sp', 'CPrintToChatAll', ('{default}[{green}导演{default}]  \\\n    {green}难度：{teamcolor}%s{default} ｜  \\\n    {teamcolor}%d{green}特{default} ｜  \\\n    {green}目标间隔：{teamcolor}%d{default}秒',)): 1,
    ('optional/AnneHappy/l4d2_dynamic_ammo.sp', 'ReplyToCommand', ('[DynAmmo] 已重算并应用。当前倍率=%.3f',)): 1,
    ('optional/AnneHappy/l4d2_hunter_patch.sp', 'ReplyToCommand', ('l4d2_hunter_patch_bonus_damage = %i',)): 1,
    ('optional/AnneHappy/l4d2_hunter_patch.sp', 'ReplyToCommand', ('l4d2_hunter_patch_convert_leap = %i',)): 1,
    ('optional/AnneHappy/l4d2_hunter_patch.sp', 'ReplyToCommand', ('l4d2_hunter_patch_crouch_pounce = %i',)): 1,
    ('optional/AnneHappy/l4d2_hunter_patch.sp', 'ReplyToCommand', ('l4d2_hunter_patch_pounce_interrupt = %i',)): 1,
    ('optional/AnneHappy/l4d_tank_damage_announce.sp', 'PrintToConsoleAll', ('%N 伤害报告：总伤：%d，拳：%d，石：%d，铁：%d',)): 1,
    ('optional/caster_assister.sp', 'ReplyToCommand', ('Usage: sm_set_specspeed_increment # (default: 0.1)',)): 1,
    ('optional/caster_assister.sp', 'ReplyToCommand', ('Usage: sm_set_specspeed_multi # (default: 1.0)',)): 1,
    ('optional/caster_assister.sp', 'ReplyToCommand', ('Usage: sm_set_vertical_increment # (default: 450.0)',)): 1,
    ('optional/caster_system.sp', 'PrintToConsole', ('/***********[casters_database]***********\\\\',)): 1,
    ('optional/caster_system.sp', 'PrintToConsole', ('>* Total Casters: %i',)): 1,
    ('optional/caster_system.sp', 'PrintToConsole', ('Caster #%i: %s',)): 1,
    ('optional/caster_system.sp', 'ReplyToCommand', ('[SM] Usage: sm_caster <player>',)): 1,
    ('optional/l4d2_ghost_warp.sp', 'ReplyToCommand', ('%s This command is not available for the server!',)): 1,
    ('optional/l4d2_mixmap.sp', 'ReplyToCommand', ('Adds <mapname> to the map selection and tags it with every mentioned tag.',)): 1,
    ('optional/l4d2_mixmap.sp', 'ReplyToCommand', ('Rank 0 is map 1, rank 1 is map 2, etc.',)): 1,
    ('optional/l4d2_mixmap.sp', 'ReplyToCommand', ('Sets tag <tag> as the tag to be used to fetch maps for map <map number> in the map list.',)): 1,
    ('optional/l4d2_mixmap.sp', 'ReplyToCommand', ('Syntax: sm_addmap <mapname> <tag1> <tag2> <...>',)): 1,
    ('optional/l4d2_mixmap.sp', 'ReplyToCommand', ('Syntax: sm_tagrank <tag> <map number>',)): 1,
    ('optional/l4d2_nobhaps.sp', 'ReplyToCommand', ('Bunnyhop is %s for survivors!', 'allowed', 'blocked')): 1,
    ('optional/l4d2_nobhaps.sp', 'ReplyToCommand', ('Bunnyhop is allowed for everyone!',)): 1,
    ('optional/l4d2_nobhaps.sp', 'ReplyToCommand', ('[Infected] Bunnyhop is %s for %s zombie class!', 'allowed', 'blocked')): 1,
    ('optional/l4d2_setscores.sp', 'ReplyToCommand', ('Scores can only be changed during readyup before the round starts.',)): 1,
    ('optional/l4d2_setscores.sp', 'ReplyToCommand', ('Usage: sm_setscores <survivor score> <infected score>',)): 1,
    ('optional/l4d2_uncommon_blocker.sp', 'ReplyToCommand', ("Uncommon class '%s' %s. Uncommon infected Flag: %d.", 'blocked', 'unblocked')): 1,
    ('optional/l4d2_weapon_attributes.sp', 'CReplyToCommand', ('- {lightgreen}%s{default}: {olive}%s', 'true', 'false')): 1,
    ('optional/l4d2_weapon_attributes.sp', 'CReplyToCommand', ('{blue}[{default}Melee stats for {green}%s{blue}]',)): 1,
    ('optional/l4d2_weapon_attributes.sp', 'CReplyToCommand', ('{blue}[{default}Weapon stats for {green}%s{blue}]',)): 1,
    ('optional/l4d2_weapon_attributes.sp', 'ReplyToCommand', ('Bad weapon name: %s.',)): 1,
    ('optional/l4d2_weapon_attributes.sp', 'ReplyToCommand', ('Syntax: sm_weapon_attributes [weapon].',)): 1,
    ('optional/l4d2_weapon_attributes.sp', 'ReplyToCommand', ('This command is not available to you!',)): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] Tank died(1), choosing a new tank',)): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] Tank died(2), choosing a new tank',)): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] Tank: %N - L4D2_GetTankCount: %i - initialTankLeft: %f - gotTankAt: %f',)): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] Tank: %N being replaced by %N',)): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] Tank: none - L4D2_GetTankCount: %i - initialTankLeft: %f - gotTankAt: %f',)): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] discarded ineligible or traitor Tank selection: %s',)): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] gotTankAt set to %f (iOldTank: %N - iNewTank: %N)',)): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] no eligible non-traitor Tank candidate; keeping Tank under AI control',)): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] oldTank: %i and deservingTank: is%s valid', '', ' NOT VALID')): 1,
    ('optional/l4d_tank_control_eq.sp', 'PrintToConsoleAll', ('[TC] pending traitor Tank takeover; keeping spawned Tank under AI control',)): 1,
    ('optional/lerpmonitor.sp', 'ReplyToCommand', ('There is nothing here!',)): 1,
    ('optional/lerpmonitor.sp', 'ReplyToCommand', ('[!] Lerp setting list:',)): 1,
    ('optional/network_quality_hint.sp', 'ReplyToCommand', ('[Network] This command is only available in game.',)): 1,
    ('optional/ratemonitor.sp', 'CReplyToCommand', ('{default}[RateMonitor] List of player netsettings({lightgreen}cmd{default}/{green}upd{default}/{olive}rate{default}):',)): 1,
    ('optional/witch_and_tankifier.sp', 'ReplyToCommand', ('[SM] Usage: sm_tank_witch_debug_profiler <times>',)): 1,
    ('specrates_test.sp', 'CReplyToCommand', ('[{green}SpecRates{default}] {blue}Success{default}: Status Rates change {olive}%s{default} --> {olive}%s{default} to {blue}%N{default}', 'Block', 'Free', 'Free', 'Block')): 1,
    ('specrates_test.sp', 'CReplyToCommand', ('[{green}SpecRates{default}] {blue}Success{default}: Status Rates is {olive}%s{default} to {blue}%N{default}', 'Block', 'Free')): 1,
    ('specrates_test.sp', 'CReplyToCommand', ('[{green}SpecRates{default}] {blue}Usage{default}: sm_changestatusrates <target>',)): 2,
    ('specrates_test.sp', 'CReplyToCommand', ('[{green}SpecRates{default}] {red}Error{default}: Invalid target.',)): 2,
    ('specrates_test.sp', 'CReplyToCommand', ('[{green}SpecRates{default}] {red}Error{default}: SpecRates is not loaded.',)): 2,
}

# Frozen allowlist of pre-existing legacy format strings mixing %t/%T with
# hardcoded natural-language text (such as "[SM] %t"). New mixed literals fail.
LEGACY_MIXED_T_ALLOWLIST: dict[tuple[str, str, str], int] = {
    ('extend/fornite_l4d.sp', 'CPrintToChat', '[SM] %t'): 4,
    ('extend/l4d_hats.sp', 'CPrintToChat', "%TAdded hat '{OLIVE}%s{LIGHTGREEN}' %d/%d"): 1,
    ('extend/l4d_hats.sp', 'CPrintToChat', '%TCannot set hat size in L4D1.'): 1,
    ('extend/l4d_hats.sp', 'CPrintToChat', "%TCould not delete hat, did not find model '{OLIVE}%s{LIGHTGREEN}'"): 1,
    ('extend/l4d_hats.sp', 'CPrintToChat', "%TLoaded hat '{OLIVE}%s{LIGHTGREEN}' on all players."): 1,
    ('extend/l4d_hats.sp', 'CPrintToChat', '%TNew hat angles: %f %f %f'): 1,
    ('extend/l4d_hats.sp', 'CPrintToChat', '%TNew hat origin: %f %f %f'): 1,
    ('extend/l4d_hats.sp', 'CPrintToChat', '%TNew hat scale: %f'): 1,
    ('extend/l4d_hats.sp', 'CPrintToChat', "%TSaved '{OLIVE}%s{LIGHTGREEN}' hat origin and angles."): 1,
    ('extend/l4d_hats.sp', 'CPrintToChat', "%TYou have deleted the hat '{OLIVE}%s{LIGHTGREEN}'"): 1,
    ('extend/l4d_hats.sp', 'CPrintToChat', "%T{GREEN}Warning: {LIGHTGREEN}Could not save '{OLIVE}%s{LIGHTGREEN}' hat origin and angles."): 1,
    ('extend/l4d_hats.sp', 'ReplyToCommand', '%TCannot find the hat index %d, values between 1 and %d'): 1,
    ('extend/l4d_hats.sp', 'ReplyToCommand', "%TCould not find the model '\\05%s'. Not adding to config."): 1,
    ('extend/l4d_hats.sp', 'ReplyToCommand', '%TReached maximum number of hats (%d)'): 1,
    ('extend/l4d_hats.sp', 'ReplyToCommand', '%TYou must add the translation for this hat or the plugin will break.'): 1,
    ('extend/lilac.sp', 'PrintToChat', '[Lilac] %T'): 1,
    ('extend/sbpp_main.sp', 'PrintToChat', '%c[%cSourceBans%c]%c %t'): 2,
    ('extend/sbpp_main.sp', 'ReplyToCommand', '%c[%cSourceBans%c]%c %t'): 2,
    ('lilac/lilac_stock.sp', 'PrintToChat', '[Lilac] %T'): 2,
    ('lilac/lilac_string.sp', 'PrintToChat', '[Lilac] %T'): 2,
    ('optional/playermanagement.sp', 'CReplyToCommand', '%t %t: sm_swap <player1> <player2> ... <playerN>'): 1,
    ('optional/playermanagement.sp', 'CReplyToCommand', '%t %t: sm_swapto <teamnum> <player1> <player2> ... <playerN>\\n%d = Spectators, %d = Survivors, %d = Infected'): 1,
    ('optional/playermanagement.sp', 'CReplyToCommand', '%t %t: sm_swapto force <teamnum> <player1> <player2> ... <playerN>\\n%d = Spectators, %d = Survivors, %d = Infected'): 1,
}

# Frozen allowlist for pre-existing missing %t/%T phrase key references in HEAD.

# Frozen allowlist of pre-existing phrase entries containing C-style printf specifiers (%s/%d/%.1f).
# New occurrences anywhere (including new languages on existing keys) are forbidden.
LEGACY_PHRASE_C_FMT_ALLOWLIST: dict[tuple[str, str], tuple[str, ...]] = {
    ('1v1_skeetstats.phrases.txt', 'ACC_AllShots'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('1v1_skeetstats.phrases.txt', 'ACC_BuckShot'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('1v1_skeetstats.phrases.txt', 'ACC_Melee'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('1v1_skeetstats.phrases.txt', 'SI'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('8ball.phrases.txt', 'Asked'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('SpecListener.phrases.txt', 'SpecListener_ClientMenuCancelledReason'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('SpecListener.phrases.txt', 'SpecListener_Cookie'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('SpecListener.phrases.txt', 'SpecListener_Executed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('SpecListener.phrases.txt', 'SpecListener_SelectedItemFoundInfo'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('ai_tank_2.phrases.txt', 'AITank2_MapTotalLaddersInitializationDetection'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('anne_server_redirect.phrases.txt', 'AnneRedirect_ChatPrompt'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('anne_server_redirect.phrases.txt', 'AnneRedirect_ChatPromptDirect'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('annehappy_dynamic_ai_difficulty.phrases.txt', 'DynamicAIDifficulty_DifficultyCurrentRoundFixed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('annehappy_dynamic_ai_difficulty.phrases.txt', 'DynamicAIDifficulty_DifficultyNextRoundFixedDifficulty'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('annehappy_dynamic_ai_difficulty.phrases.txt', 'DynamicAIDifficulty_DynamicDifficultyRoundLocked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('annehappy_dynamic_ai_difficulty.phrases.txt', 'DynamicAIDifficulty_FixedDynamicDifficulty'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('annehappy_dynamic_ai_difficulty.phrases.txt', 'DynamicAIDifficulty_L4DStatsAveragePersonalPPM'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('boomer_horde_equalizer_refactored.phrases.txt', 'BoomerHordeEqualizer_BoomedTotal'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('changelog.phrases.txt', 'Changelog_ChangeLogViewChangeLog'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('charger_incap_damage.phrases.txt', 'ChargerIncapDamage_HookTakeDamageVictimAttacker'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('charger_incap_damage.phrases.txt', 'ChargerIncapDamage_HookTakeDamageWeaponDamage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('coinflip.phrases.txt', 'Cooldown'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('coinflip.phrases.txt', 'Heads'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('coinflip.phrases.txt', 'Tails'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('coinflip.phrases.txt', 'rolled'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_AverageHealth'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_ChangeMap'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_ConfigNotFound'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_ConfigurationNotFoundUseDefault'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_CustomMaxDistance'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_HealthBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_KickedIllegalValue'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_LoadConfiguration'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_MapNotFound'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_MaximumSniperRifleEnforced'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_Round1Bonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_Round2Bonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('confoglcompmod.phrases.txt', 'ConfoglCompMod_StaticSurvivalBonusPerSurvivor'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('current.phrases.txt', 'Current'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('fix_engine.phrases.txt', 'FixEngine_AttemptedUseHealthBoostGlitch'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('fix_engine.phrases.txt', 'FixEngine_AttemptedUseLadderReloadGlitch'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('fix_engine.phrases.txt', 'FixEngine_AttemptedUseLadderSpeedGlitch'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('fix_engine.phrases.txt', 'FixEngine_IdrowndamageDamageTempHPRestore'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('fix_engine.phrases.txt', 'FixEngine_RestoreCountBeginningSeconds'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('fix_engine.phrases.txt', 'FixEngine_SuspectedUsingNoFallDamage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('fix_fastmelee.phrases.txt', 'FixFastMelee_EventWeaponFireWeaponTime'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('fix_fastmelee.phrases.txt', 'FixFastMelee_WeaponSwitchedWeaponNextAttack'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('global_chat.phrases.txt', 'GlobalChat_AllServersAskedTipTeammates'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('global_chat.phrases.txt', 'GlobalChat_FullServerNormalFullServer'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('global_chat.phrases.txt', 'GlobalChat_LFGHud'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('global_chat.phrases.txt', 'GlobalChat_LFGHudWithMessage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('global_chat.phrases.txt', 'GlobalChat_MenuTitle'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('global_chat.phrases.txt', 'GlobalChat_SummonTeammates'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('global_chat.phrases.txt', 'GlobalChat_SummonTeammatesWithMessage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_0AllGnomesRemovedConfig'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_CannotPlaceGnomeTryAgain'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_CouldNotFindIndexTeleportation'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_ErrorAddAnymoreGnomesUsed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_ErrorCannotFindGnomeConfig'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_ErrorCannotLoadGnomeConfig'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_ErrorCannotReadGnomeConfig'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_ErrorCurrentMapNotGnome'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_ErrorFailedAddMapGnome'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_FailedRemoveGnomeConfig'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_FailedSaveGnome'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_GlowTurned'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_NewAngles'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_NewOrigin'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_RemovedConfig'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_SavedOriginAnglesDataConfig'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_SavedPosAng'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_Teleported'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_Total'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('gnome.phrases.txt', 'Gnome_UsageSMGnometeleIndex1'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('hextags.phrases.txt', 'Hextags_SMTitleSetSuccessfully'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('holdout_bonus.phrases.txt', 'HoldoutBonus_DynamicBonusSummary'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_ICNavCanGenerateTotal'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_ICNavCannotGenerateSee'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_ICNavidBucketCalculationReturn'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_ICNavidBucketReturnFlag'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorClassLimitReached'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorDamageSummary'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorLimitReached'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorNextQueued'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorNextWaveRegistered'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorNoDamageBlockApplied'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorPenaltyNoDamageBlock'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorPenaltyTankDamageBlock'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorPenaltyTankDamageWarning'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorPublicScoreRequired'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorQueued'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorQuotaExhausted'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorReadyCountdown'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorRootCvarOnly'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorSameClassConsecutive'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorSpawnCountdown'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorSpawnWindow'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorSpawned'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorTankBlockApplied'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorTankBlocked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorTankCancelledSlot'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorTankDamagePunished'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorTankSpawnCountdown'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorTankSpawnWindow'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorTankTookSlot'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorWaitPromoted'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorWaiting'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorWaveBlockedNoDamage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorWaveCountdown'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_TraitorWaveStatusReserved'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_WaveStatusElapsed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_WaveStatusSiCount'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_WaveStatusState'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('infected_control.phrases.txt', 'InfectedControl_WaveStatusWaveIndex'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('join.phrases.txt', 'Join_AnneDonatePaymentCompletionPrompts'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('join.phrases.txt', 'Join_AnneDonateSponsorshipInformationSubmission'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('join.phrases.txt', 'Join_LeftGameReason'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ai_ladder_boost.phrases.txt', 'L4D2AILadderBoost_LadderAccelerationGetLadderAcceleration'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ai_ladder_boost.phrases.txt', 'L4D2AILadderBoost_LadderAccelerationRestoreOriginalSpeed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_antibaiter.phrases.txt', 'L4D2Antibaiter_AntibaiterDebugEligiblePlayerZombieclass'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_antibaiter.phrases.txt', 'L4D2Antibaiter_AntibaiterDebugMinimumProgressUnsatisfied'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_antibaiter.phrases.txt', 'L4D2Antibaiter_AntibaiterDebugSpectatorBugDetected'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_antibaiter.phrases.txt', 'L4D2Antibaiter_PanicTimerDurationTimestamp'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_antibaiter.phrases.txt', 'L4D2Antibaiter_PostMobDelayDurationTimestamp'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_bw_rock_hit.phrases.txt', 'L4D2BWRockHit_OwnerTankRockDetonate'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_bw_rock_hit.phrases.txt', 'L4D2BWRockHit_TankRockDetonate'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_bw_rock_hit.phrases.txt', 'L4D2BWRockHit_UnknownOwnerTankRockDetonate'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_bw_rock_hit.phrases.txt', 'L4D2BWRockHit_VictimAttackerClassname'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_bw_rock_hit.phrases.txt', 'L4D2BWRockHit_VictimAttackerInflictorDamageType'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_damage_show.phrases.txt', 'L4D2DamageShow_HUDAdministratorSharedExternally'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_damage_show.phrases.txt', 'L4D2DamageShow_HUDFunctionDisabledAdministratorFlag'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_damage_show.phrases.txt', 'L4D2DamageShow_SpectatorDisplayToggled'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_dirspawn.phrases.txt', 'L4D2Dirspawn_DirSpawnFailedWriteKV'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_dirspawn.phrases.txt', 'L4D2Dirspawn_DirSpawnKVGenerated'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_drop_secondary.phrases.txt', 'L4D2DropSecondary_BotReplacedPlayerReplacedBOT'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_drop_secondary.phrases.txt', 'L4D2DropSecondary_Debugging'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_drop_secondary.phrases.txt', 'L4D2DropSecondary_DetermineMeleeScriptMS'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_drop_secondary.phrases.txt', 'L4D2DropSecondary_PlayerDeathSecondary'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_drop_secondary.phrases.txt', 'L4D2DropSecondary_PlayerReplacedBotReplacedSecondary'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_drop_secondary.phrases.txt', 'L4D2DropSecondary_PlayerUsePickedSecondsondarySecondary'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_explosiondmg_prev.phrases.txt', 'L4D2ExplosiondmgPrev_TakeDamageVictimAttackerInflictor'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_fix_spawn_order.phrases.txt', 'L4D2FixSpawnOrder_DebugMessage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ghost_warp.phrases.txt', 'L4D2GhostWarp_CanUseCommandOftenWait'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ghost_warp.phrases.txt', 'L4D2GhostWarp_CommandDisabled'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ghost_warp.phrases.txt', 'L4D2GhostWarp_EnteredInvalidSurvivorIndex'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ghost_warp.phrases.txt', 'L4D2GhostWarp_EnteredWrongSurvivorName'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ghost_warp.phrases.txt', 'L4D2GhostWarp_NoSurvivorsFound'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ghost_warp.phrases.txt', 'L4D2GhostWarp_SurvivorSpecifiedNotFound'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ghost_warp.phrases.txt', 'L4D2GhostWarp_Usage1'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_ghost_warp.phrases.txt', 'L4D2GhostWarp_UsageSurvivorName'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HeadKillSoundSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HeadshotIconSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HeadshotIconTurnedSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HeadshotSoundEffectSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HeadshotSoundEffectTurnedSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HitIconSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HitIconTurnedSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HitSoundEffectSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HitSoundEffectTurnedSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HitsoundIconSetThreeItems'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_HitsoundSoundEffectPackageFour'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_IconRange'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_KillIconSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_KillIconTurnedSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_KillSoundEffectSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_KillSoundEffectTurnedSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_OverlayIcon'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hitsound.phrases.txt', 'L4D2Hitsound_SoundEffectRange'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_1Bonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_1Bonus_2'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_AddingPermHPBonusContribution'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_AddingPillsContributionTotalBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_AddingTempHPBonusEligible'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_Bonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_BonusHBDBPills'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_BonusHBDBPills_2'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_DamageBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_DirectorEndVersusModeRound'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_Distance'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_HealthBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_LostTempHPAfterAttacked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_MapHealthBonusTempHealth'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_PillsBonusMax'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_RoundBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_TeamsPerformedAbsolutelyEqualImpossible'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_TempHPDamage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_Tiebreaker'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_TiebreakerTeam1Team2'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod.phrases.txt', 'L4D2HybridScoremod_TotalBonus1000'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_1Bonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_1Bonus_2'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_AddingPermHPBonusContribution'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_AddingPillsContributionTotalBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_AddingTempHPBonusEligible'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_Bonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_BonusHBDBPills'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_BonusHBDBPills_2'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_DamageBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_DirectorEndVersusModeRound'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_Distance'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_HealthBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_LostTempHPAfterAttacked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_MapHealthBonusTempHealth'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_PillsBonusMax'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_RoundBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_TeamsPerformedAbsolutelyEqualImpossible'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_TempHPDamage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_Tiebreaker'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_TiebreakerTeam1Team2'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_hybrid_scoremod_zone.phrases.txt', 'L4D2HybridScoremodZone_TotalBonus1000'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_item_hint.phrases.txt', 'L4D2ItemHint_HintPlayerMarkedItem'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_item_hint.phrases.txt', 'L4D2ItemHint_PlayerMarkedItem'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_item_hint.phrases.txt', 'L4D2ItemHint_PlayerMarkedItemHighlighted'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_lagcomp_manager.phrases.txt', 'L4D2LagcompManager_ErrorCouldNotFindEntity'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_lagcomp_manager.phrases.txt', 'L4D2LagcompManager_ErrorEntityNeverAddedArray'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_lagcomp_manager.phrases.txt', 'L4D2LagcompManager_ErrorEntityNotRemovedAfter'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_lagcomp_manager.phrases.txt', 'L4D2LagcompManager_SuccessfullyEntityRemovedAfterDestroyed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_lagcomp_manager.phrases.txt', 'L4D2LagcompManager_SuccessfullyEntitySuccessfullyAddedArray'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_lobby_match_manager.phrases.txt', 'LMM_CampaignLobbyReleased'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_magnum_incap.phrases.txt', 'L4D2MagnumIncap_ClientWeapon'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_map_transitions.phrases.txt', 'L4D2MapTransitions_MTStartingTransition'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_map_vote.phrases.txt', 'L4D2MapVote_InitiatesVoteChangeMap'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_map_vote.phrases.txt', 'L4D2MapVote_InitiatesVoteReplacementCampaign'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_map_vote.phrases.txt', 'L4D2MapVote_InitiatesVoteSetsNextMap'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_map_vote.phrases.txt', 'L4D2MapVote_NextMapSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_map_vote.phrases.txt', 'L4D2MapVote_VPKRefreshCooldownRemaining'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_melee_damage_control.phrases.txt', 'L4D2MeleeDamageControl_ClassName'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_melee_damage_control.phrases.txt', 'L4D2MeleeDamageControl_MeleeDmgControlChargerAttacker'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_melee_damage_control.phrases.txt', 'L4D2MeleeDamageControl_MeleeDmgControlTankAttacker'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_melee_damage_control.phrases.txt', 'L4D2MeleeDamageControl_MeleeDmgFixInfectedClass'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_mixmap.phrases.txt', 'Change_Map_First'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_mixmap.phrases.txt', 'Cvote_Title'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_mixmap.phrases.txt', 'Force_Start'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_mixmap.phrases.txt', 'Show_Next_Map'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_mixmap.phrases.txt', 'Start_Mixmap'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_mm_adminmenu.phrases.txt', 'L4D2MMAdminMenu_SMAdminForcingMapChange'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_nobhaps.phrases.txt', 'L4D2Nobhaps_SpeedMaxSpeed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_nosey_parker.phrases.txt', 'L4D2NoseyParker_DmgReportTookDamage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_pistol_delay.phrases.txt', 'L4D2PistolDelay_EntityCreatedEntity'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_pistol_delay.phrases.txt', 'L4D2PistolDelay_WeaponOldFireTimeCurrent'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_playstats.phrases.txt', 'L4D2Playstats_StatsCommandUnknownArgumentType'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_playstats.phrases.txt', 'L4D2Playstats_StatsPrefInvalidValueType'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_CapInfected'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_CapInfectedIncapacitated'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_CapSmoker'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_CapSurvivor'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_CapSurvivorIncapacitated'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_CommonsDistMeleeCount'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_CommonsIncapacitatedDist'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_IntTargetIncapacitated'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_NewTarget'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_NewTargetShoot'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_NewTargetShoved'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_ShovedFlying'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sb_fix.phrases.txt', 'L4D2SBFix_Witch'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_scoremod.phrases.txt', 'L4D2Scoremod_CustomMaxDistance'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_scoremod.phrases.txt', 'L4D2Scoremod_Difference'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_scoremod.phrases.txt', 'L4D2Scoremod_HealthBonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_scoremod.phrases.txt', 'L4D2Scoremod_Round1Bonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_scoremod.phrases.txt', 'L4D2Scoremod_Round1BonusDifference'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_scoremod.phrases.txt', 'L4D2Scoremod_Round2Bonus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_setscores.phrases.txt', 'L4D2Setscores_ScoresSetSurInf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_setscores.phrases.txt', 'L4D2Setscores_ScoresSetSurInfVote'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_si_ffblock.phrases.txt', 'L4D2SIFfblock_HookPlayerTakeDamageVictim'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_si_ffblock.phrases.txt', 'L4D2SIFfblock_HookWitchTakeDamageVictim'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_smoker_drag_damage_interval.phrases.txt', 'L4D2SmokerDragDamageInterval_DebugVictimDamageTimeGame'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_smoker_drag_damage_interval.phrases.txt', 'L4D2SmokerDragDamageInterval_TongueContinuityChokeDragDamage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_smoker_drag_damage_interval.phrases.txt', 'L4D2SmokerDragDamageInterval_TongueContinuityDragChokeDamage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_sniper_bodyshot.phrases.txt', 'L4D2SniperBodyshot_VictimAttackerHitgroupWeapon'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_announce.phrases.txt', 'L4D2TankAnnounce_Hint'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_announce.phrases.txt', 'L4D2TankAnnounce_TankControllerGenerated'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_announce.phrases.txt', 'L4D2TankAnnounce_TankControllerGenerated_2'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_announce.phrases.txt', 'Spawned'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_damage_cvars.phrases.txt', 'L4D2TankDamageCvars_VictimAttackerInflictorDamageType'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_flying_incap.phrases.txt', 'L4D2TankFlyingIncap_FlyingIncapStateLine'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_horde_monitor.phrases.txt', 'L4D2TankHordeMonitor_HordeNoteWaveZombiesStarted'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_horde_monitor.phrases.txt', 'L4D2TankHordeMonitor_HordeZombieWaveTemporarilySuspended'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_horde_monitor.phrases.txt', 'TankPlay'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tank_horde_monitor.phrases.txt', 'UntilHordeStarts'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tankrage.phrases.txt', 'L4D2Tankrage_EverythingReset'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tankrage.phrases.txt', 'L4D2Tankrage_FrusGrace'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tankrage.phrases.txt', 'L4D2Tankrage_SetGrace'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tankrage.phrases.txt', 'L4D2Tankrage_Tank'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_tankrage.phrases.txt', 'SurvivorsRunBack'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_uncommon_blocker.phrases.txt', 'L4D2UncommonBlocker_2BlockedUncommonInfectedEntity'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_uncommon_blocker.phrases.txt', 'L4D2UncommonBlocker_SpawnedNewInfectedEntityLocation'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d2_uncommon_blocker.phrases.txt', 'L4D2UncommonBlocker_UncommonInfectedSpawnedEntityModel'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_backjump_fix.phrases.txt', 'L4DBackjumpFix_OtherSolid'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_blackandwhite.phrases.txt', 'L4DBlackandwhite_BlackWhite'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_boss_percent.phrases.txt', 'TankOn'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_boss_percent.phrases.txt', 'WitchOn'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_boss_vote.phrases.txt', 'SetBosses'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_boss_vote.phrases.txt', 'SetOnlyTank'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_boss_vote.phrases.txt', 'SetOnlyWitch'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_boss_vote.phrases.txt', 'SetTank'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_boss_vote.phrases.txt', 'SetWitch'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_multi_witches.phrases.txt', 'L4DMultiWitches_L4DWitchesStartTimerMin'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_multi_witches.phrases.txt', 'L4DMultiWitches_WitchSpawnedMaxAlive'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_no_cans.phrases.txt', 'L4DNoCans_EntityModel'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_player_count_unload_mode.phrases.txt', 'L4DPlayerCountUnloadMode_AdministratorNotPresentCurrentlyRestricted'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_player_count_unload_mode.phrases.txt', 'L4DPlayerCountUnloadMode_AdministratorNotPresentPlayersAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_player_count_unload_mode.phrases.txt', 'L4DPlayerCountUnloadMode_GoodServerReserved'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_player_count_unload_mode.phrases.txt', 'L4DPlayerCountUnloadMode_PeakNormalSingle'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_player_count_unload_mode.phrases.txt', 'L4DPlayerCountUnloadMode_TimeRestricted'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_random_beam_item.phrases.txt', 'L4DRandomBeamItem_BeamIndexTargetIndexClassname'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_rock_lagcomp.phrases.txt', 'L4DRockLagcomp_EntityLocation'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_rock_lagcomp.phrases.txt', 'L4DRockLagcomp_RockHealth'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_rock_lagcomp.phrases.txt', 'L4DRockLagcomp_WeaponRange'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_rock_lagcomp.phrases.txt', 'L4DRockLagcomp_WeaponRangeDamageRockHealth'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_AboutVersion'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_AdrenalineGivenAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_AdrenalineGivenSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_ChargerMultiHitAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_ChargerSaveAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_ChargerSaveSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_ClearQueryFailed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_CommonKillsRewardAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_CurrentMapTime'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_CurrentMapTimeConsole'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_CurrentQuarterRanked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_CurrentQuarterUnranked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_DefibReviveAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_DefibReviveSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_DeployExplosiveAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_DeployIncendiaryAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_DeployUnknownAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_FastQueryError'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_FastQueryFailed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_FastestTimeWithBuy'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_FastestTimeWithoutBuy'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_FriendlyFirePenaltyAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_FriendlyFireVictimPenaltyAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_FriendlyFireVictimPenaltySelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_FullStatsUrl'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_GasCanPouredAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_GenericPointsAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_HeadshotRatio'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_HeadshotSpecialKillAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_HeadshotSpecialKillSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_HealTeammateAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_HealTeammateSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_IncapSurvivorAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_IncapSurvivorSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_InfectedDamageRewardAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_InfectedEnteredSafeRoomPenaltyAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_JockeySaveAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_JockeySaveSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_LedgeHangAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_LedgeHangSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MapCompletionTime'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MapRecordDetails'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MapRecordImprovedCurrent'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MapRecordImprovedPlayer'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MapRecordNotImproved'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MapRecordNotImprovedAnne'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MapRecordSummary'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MapRecordTeamCount'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_ModeRank'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MotdMessage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_MotdUpdateError'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NewPlayerAllNewbieFinale'): ('root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NewPlayerAllNewbieRoundSummary'): ('root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NewPlayerAllNewbieSafeRoom'): ('root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NewPlayerAllNewbieStatus'): ('root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NewPlayerFinaleMultiplier'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NewPlayerRoundSummary'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NewPlayerSafeRoomMultiplier'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NewPlayerStatus'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NicePounceAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NicePounceSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_NoBuyBonusAwarded'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PerfectBoomAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PerfectPounceAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PerfectPounceSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PillsGivenAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PillsGivenSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlayerJoinedModeRanked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlayerJoinedModeUnranked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlayerJoinedOverallRanked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlayerJoinedOverallUnranked'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlayerPPMMenuItem'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlayerPointsMenuItem'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlayerRankTitle'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlayerScoreMenuItem'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlayerStatsCleared'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PlaytimeHours'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PointsAndPlayer'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_PointsPerMinute'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_ProtectedTeammateAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_QuarterPoints'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_QuarterRank'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_QuarterRankFell'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_QuarterRankRose'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_QuarterRankingEntered'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_QuarterRankingLeft'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_QuarterTop10Title'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_QuickChargerKillAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_RankMessage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_RescueClosetAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_RescueClosetSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_ReviveTeammateAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_ReviveTeammateSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_SpecialKillAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_SpecialKillSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_SpecialSaveSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TankDamageRewardAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TankRockHitAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TankRockHitSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TeamIncapPenaltyAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TeamIncapPenaltySelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TeamKillPenaltyAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TeamKillPenaltySelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TimeHoursMinutesSeconds'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TimeMinutesSeconds'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_TimeSeconds'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_WitchCrownReward'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_WitchKillAll'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_stats.phrases.txt', 'L4DStats_WitchKillSelf'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:chi', 'root:en', 'root:jp', 'root:ko', 'root:vi', 'root:zho', 'vi:vi', 'zho:zho'),
    ('l4d_tank_control_eq.phrases.txt', 'BecomeTank'): ('jp:jp', 'ko:ko', 'vi:vi', 'zho:zho'),
    ('l4d_tank_control_eq.phrases.txt', 'UnableGiveTank'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_tank_damage_announce.phrases.txt', 'DealtToTank'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_tank_damage_announce.phrases.txt', 'HealthRemaining'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_tank_damage_announce.phrases.txt', 'L4DTankDamageAnnounce_RemainingBloodVolume'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_tank_damage_announce.phrases.txt', 'L4DTankDamageAnnounce_SurvivalTime'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_tank_damage_announce.phrases.txt', 'L4DTankDamageAnnounce_TankDamageSummaryLine'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_tank_damage_announce.phrases.txt', 'L4DTankDamageAnnounce_TankSurvivalTime'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_tank_damage_announce.phrases.txt', 'PercentDamage'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_texture_manager_block.phrases.txt', 'L4DTextureManagerBlock_MathackDetectorKickedUsingMathack'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_weapon_limits.phrases.txt', 'Full'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_witch_damage_announce.phrases.txt', 'L4DWitchDamageAnnounce_WitchDamageLine'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('l4d_witch_damage_announce.phrases.txt', 'L4DWitchDamageAnnounce_WitchHealthRemaining'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('left4dhooks_test.phrases.txt', 'Left4DHooksTest_Deton'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('left4dhooks_test.phrases.txt', 'Left4DHooksTest_Deton_2'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('left4dhooks_test.phrases.txt', 'Left4DHooksTest_Trace'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('lerpmonitor.phrases.txt', 'Lerpmonitor_Lerp'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('lerpmonitor.phrases.txt', 'Lerpmonitor_LerpChanges'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('lerpmonitor.phrases.txt', 'Lerpmonitor_LerpIllegalChangeLerpGame'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('lerpmonitor.phrases.txt', 'Lerpmonitor_LerpWarningLerpValueIllegal'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('lerpmonitor.phrases.txt', 'Lerpmonitor_Lerp_2'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('lilac.phrases.txt', 'LILAC_LittleAntiCheatDetectedUsing'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('lilac.phrases.txt', 'LILAC_WarningKickedSecondsondsPingStays'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('map_changer.phrases.txt', 'MapChanger_RescueMapEnabledFailedAutomatically'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('map_changer.phrases.txt', 'MapChanger_VoteWhetherEnableRescueMap'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('match_vote.phrases.txt', 'NotEnoughPlayers'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('match_vote.phrases.txt', 'Title_ChangeConfogl'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('match_vote.phrases.txt', 'Title_Config'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('match_vote.phrases.txt', 'Title_LoadConfig'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('match_vote.phrases.txt', 'VoteInProgress'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('network_quality_hint.phrases.txt', 'NetworkQualityHint_AbnormalDelayPacketLossOpen'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('network_quality_hint.phrases.txt', 'NetworkQualityHint_AbnormalityNetworkStatusDetectedCurrent'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('network_quality_hint.phrases.txt', 'NetworkQualityHint_CurrentNetworkPingMSLoss'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('network_quality_hint.phrases.txt', 'NetworkQualityHint_DetectionCaliberChokeUseDirection'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('network_quality_hint.phrases.txt', 'NetworkQualityHint_OpenIPPageCopyConnect'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('network_quality_hint.phrases.txt', 'NetworkQualityHint_ThirdLineServersGivePriority'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('pause.phrases.txt', 'CountdownReadyDelay'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('pause.phrases.txt', 'DurationPause'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('pause.phrases.txt', 'ForcePauseAdmin'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('pause.phrases.txt', 'InitiatorPause'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('pause.phrases.txt', 'PanelDate'): ('chi:chi', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('pause.phrases.txt', 'PanelSlots'): ('es:es', 'pt:pt', 'root:en'),
    ('pause.phrases.txt', 'PauseDelay'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('pause.phrases.txt', 'PauseLimit'): ('chi:chi', 'jp:jp', 'ko:ko', 'vi:vi', 'zho:zho'),
    ('pause.phrases.txt', 'Pause_PauseChatMessage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('pause.phrases.txt', 'UnpauseInfected'): ('es:es', 'pt:pt', 'root:en'),
    ('pause.phrases.txt', 'UnpauseSurvivors'): ('es:es', 'pt:pt', 'root:en'),
    ('pause.phrases.txt', 'UnreadyInfected'): ('es:es', 'pt:pt', 'root:en'),
    ('pause.phrases.txt', 'UnreadySurvivors'): ('es:es', 'pt:pt', 'root:en'),
    ('playermanagement.phrases.txt', 'ValidTeams'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('ratemonitor.phrases.txt', 'Ratemonitor_RatesAdjustRatesValuesHigher'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('ratemonitor.phrases.txt', 'Ratemonitor_RatesChangeNetsettingsBack'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('ratemonitor.phrases.txt', 'Ratemonitor_RatesIllegalyChangedNetsettingsMidgame'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('ratemonitor.phrases.txt', 'Ratemonitor_RatesKickedDueIllegalNetsettings'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('ratemonitor.phrases.txt', 'Ratemonitor_RatesKickedIllegalNetsettings'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('ratemonitor.phrases.txt', 'Ratemonitor_RatesMovedSpectatorsIllegalNetsettings'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('ratemonitor.phrases.txt', 'Ratemonitor_RatesNetsettingsChanged'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('ratemonitor.phrases.txt', 'Ratemonitor_RatesNetsettingsSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('ratemonitor.phrases.txt', 'Ratemonitor_RatesNetsettingsSetIllegalValues'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('readyup.phrases.txt', 'Readyup_CanOnlyUnreadyTimesRound'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rpg.phrases.txt', 'RPG_BoughtItemWithPoints'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rpg.phrases.txt', 'RPG_FirstFreePurchase'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rpg.phrases.txt', 'RPG_Message'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rpg.phrases.txt', 'RPG_TitleUpdatedSuccessfullyNewTitle'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rygive.phrases.txt', 'RYGive_AdminSpawnedInfected'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rygive.phrases.txt', 'RYGive_AllPlayersWeaponManeuverabilitySet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rygive.phrases.txt', 'RYGive_FriendlyDamageCoefficientSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rygive.phrases.txt', 'RYGive_ImmuneDamage'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rygive.phrases.txt', 'RYGive_ImmuneSpecialSenseControl'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('rygive.phrases.txt', 'RYGive_WeaponManeuverabilitySet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('safe_door_spam.phrases.txt', 'Door_Wait'): ('chi:chi', 'es:es', 'hu:hu', 'jp:jp', 'ko:ko', 'root:en', 'ru:ru', 'vi:vi', 'zho:zho'),
    ('sam_vs.phrases.txt', 'SAMVS_DebugPressedButton'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sam_vs.phrases.txt', 'SAMVS_DebugSAMCheckIdlesAFK'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sam_vs.phrases.txt', 'SAMVS_DebugSAMCheckIdlesMoved'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sam_vs.phrases.txt', 'SAMVS_DebugSAMTimeKillTimer'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('server.phrases.txt', 'Server_PromptFirstGroupWipeoutContinue'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('server.phrases.txt', 'Server_WatchingChatBlue'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('server.phrases.txt', 'Server_WatchingChatRed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('simple_witch_bonus.phrases.txt', 'SimpleWitchBonus_KillingWitchAwardedPoints'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('slots_vote.phrases.txt', 'LimitSlots'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'pt:pt', 'root:en', 'vi:vi', 'zho:zho'),
    ('sourcebans.phrases.txt', 'SourceBans_AlreadyBanned'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sourcebans.phrases.txt', 'SourceBans_FailedBan'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sourcebans.phrases.txt', 'SourceBans_NoActiveBansFoundFilter'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sourcebans.phrases.txt', 'SourceBans_SMAddbanFailed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sourcebans.phrases.txt', 'SourceBans_SMBanipFailed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sourcebans.phrases.txt', 'SourceBans_SMUnbanFailed'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sourcebans.phrases.txt', 'SourceBans_SuccessfullyBanned'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('sourcebans.phrases.txt', 'SourceBans_SuccessfullyUnbanned'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_AnneVoteTitle'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_AnneVoteTitleTraitor'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_CampaignVoteTitle'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_CampaignVoteTitleRelax'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_ChangeVoteTitle'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_PresetDeleted'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_PresetListHeader'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_PresetListItem'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_PresetSaved'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_PresetVoteTitle'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('spawn_vote_menu.phrases.txt', 'SpawnVote_PresetVoteTitleRelax'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('specrates.phrases.txt', 'Specrates_SpecRatesNumberSpectatorsExceeds'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_chat_select.phrases.txt', 'SurvivorChatSelect_CouldnLoadDefaultCharacterType'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_chat_select.phrases.txt', 'SurvivorChatSelect_DefaultCharacterSet'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'ReportCI_Absolute'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'ReportCI_Full'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'ReportCI_Percent'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'ReportFF_Absolute'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'ReportFF_Full'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'ReportFF_Percent'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'ReportSI_Absolute'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'ReportSI_Full'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'ReportSI_Percent'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'SurvivorMVP_PharmacyMVPStatisticsLine'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'YourRankCI'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'YourRankFF'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp.phrases.txt', 'YourRankSI'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp_test.phrases.txt', 'SurvivorMVPTest_CIPercentClient'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp_test.phrases.txt', 'SurvivorMVPTest_CommonKillsClient'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp_test.phrases.txt', 'SurvivorMVPTest_DamageClient'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp_test.phrases.txt', 'SurvivorMVPTest_DamagePercentClient'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('survivor_mvp_test.phrases.txt', 'SurvivorMVPTest_SIKillsClient'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('teamflip.phrases.txt', 'FlippedInfected'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('teamflip.phrases.txt', 'FlippedSurvivor'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('teamflip.phrases.txt', 'Wait'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('text.phrases.txt', 'Text_AiDifficulty'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('text.phrases.txt', 'Text_SpawnDistanceMin'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('text.phrases.txt', 'Text_SpecialInfected'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('text.phrases.txt', 'Text_TeleportUnseen'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('text.phrases.txt', 'Text_TraitorStatusDisabled'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('text.phrases.txt', 'Text_TraitorStatusEnabled'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('text.phrases.txt', 'Text_Weapon'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('veterans.phrases.txt', 'Veterans_PlayerTimeDetectionPlayerPlaying'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('veterans.phrases.txt', 'Veterans_PlayerTimeDetectionPlayerTotal'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('weapon_loadout.phrases.txt', 'SurvivorsGet'): ('chi:chi', 'es:es', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('witch_announce.phrases.txt', 'WitchAnnounce_StillSomeBloodLeft'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
    ('witch_announce.phrases.txt', 'WitchAnnounce_WitchDamageLine'): ('chi:chi', 'jp:jp', 'ko:ko', 'root:en', 'vi:vi', 'zho:zho'),
}

# Frozen allowlist of pre-existing phrase entries whose {N} placeholders are not declared in root #format.
LEGACY_PHRASE_FORMAT_MISMATCH_ALLOWLIST: frozenset[tuple[str, str, str, str]] = frozenset({
    ('basetriggers.phrases.txt', 'ar', 'Timeleft', 'ar'),
    ('basetriggers.phrases.txt', 'hu', 'MaxRoundsAppend', 'hu'),
    ('funcommands.phrases.txt', 'nl', 'Toggled TimeBomb on target', 'nl'),
    ('nextmap.phrases.txt', 'ar', 'Next Map', 'ar'),
    ('playercommands.phrases.txt', 'ar', 'Dead Player Rename', 'ar'),
    ('plugin.basecommands.txt', 'fi', 'Permabanned player reason', 'fi'),
    ('plugin.basecommands.txt', 'hu', 'No access to cvar', 'hu'),
    ('rockthevote.phrases.txt', 'ar', 'Map Already In Vote', 'ar'),
    ('rockthevote.phrases.txt', 'ar', 'Map Inserted', 'ar'),
    ('rockthevote.phrases.txt', 'ar', 'Map Nominated', 'ar'),
    ('slots_vote.phrases.txt', 'chi', 'LimitSlotsBelow', 'chi'),
    ('slots_vote.phrases.txt', 'jp', 'LimitSlotsBelow', 'jp'),
    ('slots_vote.phrases.txt', 'ko', 'LimitSlotsBelow', 'ko'),
    ('slots_vote.phrases.txt', 'root', 'LimitSlotsBelow', 'en'),
    ('slots_vote.phrases.txt', 'vi', 'LimitSlotsBelow', 'vi'),
    ('slots_vote.phrases.txt', 'zho', 'LimitSlotsBelow', 'zho'),
})

# Frozen allowlist of pre-existing inline "chi" keys inside root phrase files that also have chi/*.txt.
LEGACY_INLINE_CHI_ALLOWLIST: dict[str, tuple[str, ...]] = {
    'join.phrases.txt': ('Join_CharacterAdminSwap', 'Join_CharacterAdminTitle', 'Join_ModelAdminItem', 'Join_ModelChoiceTitle', 'Join_ModelTargetTitle', 'Join_ModelTooLate', 'Join_NoAvailableSurvivorBot', 'Join_SurvivorBotTakeoverFailed', 'Join_SwapCharDone', 'Join_SwapCharFailed', 'Join_SwapCharInvalidState', 'Join_SwapCharMenuTitle', 'Join_SwapCharNoTargets', 'Join_SwapCharTargetUnavailable', 'Join_SwapCharTooLate'),
    'l4d_stats.phrases.txt': ('L4DStats_ASurvivor', 'L4DStats_AboutAuthor', 'L4DStats_AboutDescription', 'L4DStats_AboutTitle', 'L4DStats_AboutVersion', 'L4DStats_AdminCategory', 'L4DStats_AdminClearAll', 'L4DStats_AdminClearCurrentPlayers', 'L4DStats_AdminClearMapTimes', 'L4DStats_AdminClearMaps', 'L4DStats_AdminClearPlayers', 'L4DStats_AdminClearRecordedMapsTitle', 'L4DStats_AdminClearRecordedTimes', 'L4DStats_AdminClearTitle', 'L4DStats_AdminRemoveCustomMaps', 'L4DStats_AdrenalineGivenAll', 'L4DStats_AdrenalineGivenSelf', 'L4DStats_AlarmCarPenalty', 'L4DStats_All', 'L4DStats_AllMapStatsCleared', 'L4DStats_AllMapTimesRemoved', 'L4DStats_AllPlayerStatsCleared', 'L4DStats_AllPlayersLostRoundPenalty', 'L4DStats_AllStatsCleared', 'L4DStats_AllSurvivorsLostRoundPenalty', 'L4DStats_AlreadyFirst', 'L4DStats_Back', 'L4DStats_BoomerNoDeathReward', 'L4DStats_ChargerMultiHitAll', 'L4DStats_ChargerMultiHitSelf', 'L4DStats_ChargerSaveAll', 'L4DStats_ChargerSaveSelf', 'L4DStats_ClassBoomer', 'L4DStats_ClassCharger', 'L4DStats_ClassHunter', 'L4DStats_ClassJockey', 'L4DStats_ClassSmoker', 'L4DStats_ClassSpitter', 'L4DStats_ClassTank', 'L4DStats_ClassUnknown', 'L4DStats_ClassWitch', 'L4DStats_ClearDatabaseConfirm', 'L4DStats_ClearDatabaseServerDisabled', 'L4DStats_ClearDatabaseStarted', 'L4DStats_ClearMapsRollback', 'L4DStats_ClearPlayerStatsTitle', 'L4DStats_ClearPlayersRollback', 'L4DStats_ClearQueryFailed', 'L4DStats_ClearRanksSuccess', 'L4DStats_ClearStatsFailure', 'L4DStats_ClearStatsSuccess', 'L4DStats_ClearTimedMapsRollback', 'L4DStats_Close', 'L4DStats_CommandInGameOnly', 'L4DStats_CommandUnavailableFromServer', 'L4DStats_CommonKilled', 'L4DStats_CommonKillsRewardAll', 'L4DStats_CommonKillsRewardSelf', 'L4DStats_ConfirmCleanInactivePlayers', 'L4DStats_ConfirmClearAllMapTimes', 'L4DStats_ConfirmClearAllStats', 'L4DStats_ConfirmClearCoopMapTimes', 'L4DStats_ConfirmClearMutationMapTimes', 'L4DStats_ConfirmClearPlayerMapStats', 'L4DStats_ConfirmClearPlayerStats', 'L4DStats_ConfirmClearRealismMapTimes', 'L4DStats_ConfirmClearSurvivalMapTimes', 'L4DStats_ConfirmRemoveCustomMaps', 'L4DStats_ConsolePrefix', 'L4DStats_CoopMapTimesClearFailed', 'L4DStats_CoopMapTimesClearSuccess', 'L4DStats_CurrentMapTime', 'L4DStats_CurrentMapTimeConsole', 'L4DStats_CurrentPoints', 'L4DStats_CurrentQuarterRanked', 'L4DStats_CurrentQuarterUnranked', 'L4DStats_CurrentRank', 'L4DStats_CustomMapsRemoveFailed', 'L4DStats_CustomMapsRemoved', 'L4DStats_DefibReviveAll', 'L4DStats_DefibReviveSelf', 'L4DStats_DeployExplosiveAll', 'L4DStats_DeployExplosiveSelf', 'L4DStats_DeployIncendiaryAll', 'L4DStats_DeployIncendiarySelf', 'L4DStats_DeployUnknownAll', 'L4DStats_DeployUnknownSelf', 'L4DStats_FastQueryError', 'L4DStats_FastQueryFailed', 'L4DStats_FastestTimeWithBuy', 'L4DStats_FastestTimeWithoutBuy', 'L4DStats_FinaleInfectedPenalty', 'L4DStats_FinaleSurvivorReward', 'L4DStats_FriendlyFirePenaltyAll', 'L4DStats_FriendlyFirePenaltySelf', 'L4DStats_FriendlyFireVictimPenaltyAll', 'L4DStats_FriendlyFireVictimPenaltySelf', 'L4DStats_FullStatsUrl', 'L4DStats_GamemodeCoop', 'L4DStats_GamemodeMutations', 'L4DStats_GamemodeRealism', 'L4DStats_GamemodeRealismVersus', 'L4DStats_GamemodeScavenge', 'L4DStats_GamemodeSurvival', 'L4DStats_GamemodeUnknown', 'L4DStats_GamemodeVersus', 'L4DStats_GasCanPouredAll', 'L4DStats_GasCanPouredSelf', 'L4DStats_GenericPointsAll', 'L4DStats_GenericPointsSelf', 'L4DStats_HeadshotRatio', 'L4DStats_HeadshotSpecialKillAll', 'L4DStats_HeadshotSpecialKillSelf', 'L4DStats_Headshots', 'L4DStats_HealTeammateAll', 'L4DStats_HealTeammateSelf', 'L4DStats_HordeNoIncapReward', 'L4DStats_IncapSurvivorAll', 'L4DStats_IncapSurvivorSelf', 'L4DStats_InfectedDamageRewardAll', 'L4DStats_InfectedDamageRewardSelf', 'L4DStats_InfectedEnteredSafeRoomPenaltyAll', 'L4DStats_InfectedEnteredSafeRoomPenaltySelf', 'L4DStats_JockeySaveAll', 'L4DStats_JockeySaveSelf', 'L4DStats_LedgeHangAll', 'L4DStats_LedgeHangSelf', 'L4DStats_MapCompletionTime', 'L4DStats_MapNeverPlayed', 'L4DStats_MapRecordDetails', 'L4DStats_MapRecordDifficultyEasy', 'L4DStats_MapRecordDifficultyExpert', 'L4DStats_MapRecordDifficultyExtreme', 'L4DStats_MapRecordDifficultyHard', 'L4DStats_MapRecordDifficultyNeri', 'L4DStats_MapRecordDifficultyNormal', 'L4DStats_MapRecordDifficultyUnknown', 'L4DStats_MapRecordImprovedCurrent', 'L4DStats_MapRecordImprovedPlayer', 'L4DStats_MapRecordModeHardcore', 'L4DStats_MapRecordModeNormal', 'L4DStats_MapRecordModeShotgun', 'L4DStats_MapRecordNotImproved', 'L4DStats_MapRecordNotImprovedAnne', 'L4DStats_MapRecordSummary', 'L4DStats_MapRecordTeam', 'L4DStats_MapRecordTeamCount', 'L4DStats_MapTimeInvalidBunnyHop', 'L4DStats_MapTimeInvalidMultiplayerMode', 'L4DStats_MapTimeInvalidSettings', 'L4DStats_MapTimeTooShortNoReward', 'L4DStats_MapTimeTooShortNotRecorded', 'L4DStats_MapTimerNotStarted', 'L4DStats_MapTimesRemoveFailed', 'L4DStats_MedkitReductionL4D1', 'L4DStats_MedkitReductionL4D2', 'L4DStats_MenuAbout', 'L4DStats_MenuAllMapTimes', 'L4DStats_MenuCurrentMapTime', 'L4DStats_MenuCurrentRank', 'L4DStats_MenuNextRank', 'L4DStats_MenuOtherPlayerPPM', 'L4DStats_MenuOtherPlayerRank', 'L4DStats_MenuQuarterTop10', 'L4DStats_MenuSettings', 'L4DStats_MenuThisMapTimes', 'L4DStats_MenuTop10', 'L4DStats_MenuTop10PPM', 'L4DStats_ModeNeverPlayed', 'L4DStats_ModeRank', 'L4DStats_ModeTimesTitle', 'L4DStats_More', 'L4DStats_MoreEllipsis', 'L4DStats_MotdCreateFailed', 'L4DStats_MotdMessage', 'L4DStats_MotdPrepareFailed', 'L4DStats_MotdUpdateError', 'L4DStats_MotdUpdateFailed', 'L4DStats_MotdUpdateSuccess', 'L4DStats_MutationMapTimesClearFailed', 'L4DStats_MutationMapTimesClearSuccess', 'L4DStats_NewPlayerAllNewbieFinale', 'L4DStats_NewPlayerAllNewbieRoundSummary', 'L4DStats_NewPlayerAllNewbieSafeRoom', 'L4DStats_NewPlayerAllNewbieStatus', 'L4DStats_NewPlayerFinaleMultiplier', 'L4DStats_NewPlayerRoundSummary', 'L4DStats_NewPlayerSafeRoomMultiplier', 'L4DStats_NewPlayerStatus', 'L4DStats_NextRankPointsNeeded', 'L4DStats_NextRankTitle', 'L4DStats_NicePounceAll', 'L4DStats_NicePounceSelf', 'L4DStats_No', 'L4DStats_NoBuyBonusAdvancedBotsDisabled', 'L4DStats_NoBuyBonusAwarded', 'L4DStats_NoBuyBonusBunnyHopDisabled', 'L4DStats_NoFastestTimeYet', 'L4DStats_NoWitchDisturbanceReward', 'L4DStats_NotImplemented', 'L4DStats_OverallRank', 'L4DStats_OwnStatsCleared', 'L4DStats_PerfectBoomAll', 'L4DStats_PerfectBoomSelf', 'L4DStats_PerfectPounceAll', 'L4DStats_PerfectPounceSelf', 'L4DStats_PillsGivenAll', 'L4DStats_PillsGivenSelf', 'L4DStats_PlayerCleaningDisabled', 'L4DStats_PlayerCleaningFailed', 'L4DStats_PlayerCleaningSuccess', 'L4DStats_PlayerJoinedModeRanked', 'L4DStats_PlayerJoinedModeUnranked', 'L4DStats_PlayerJoinedOverallRanked', 'L4DStats_PlayerJoinedOverallUnranked', 'L4DStats_PlayerPPMMenuItem', 'L4DStats_PlayerPPMTitle', 'L4DStats_PlayerPointsMenuItem', 'L4DStats_PlayerRankTitle', 'L4DStats_PlayerRanksTitle', 'L4DStats_PlayerScoreMenuItem', 'L4DStats_PlayerStatsClearFailed', 'L4DStats_PlayerStatsCleared', 'L4DStats_PlaytimeHours', 'L4DStats_PlaytimeMinutes', 'L4DStats_PointsAndPlayer', 'L4DStats_PointsPerMinute', 'L4DStats_ProtectedTeammateAll', 'L4DStats_ProtectedTeammateSelf', 'L4DStats_QuarterLabel', 'L4DStats_QuarterPoints', 'L4DStats_QuarterRank', 'L4DStats_QuarterRankFell', 'L4DStats_QuarterRankRose', 'L4DStats_QuarterRankingEntered', 'L4DStats_QuarterRankingLeft', 'L4DStats_QuarterRankingQueryFailed', 'L4DStats_QuarterRankingUnavailable', 'L4DStats_QuarterTop10Title', 'L4DStats_QuickChargerKillAll', 'L4DStats_QuickChargerKillSelf', 'L4DStats_RankDisabledNotEnoughPlayers', 'L4DStats_RankFell', 'L4DStats_RankMenuHint', 'L4DStats_RankMenuTitle', 'L4DStats_RankMessage', 'L4DStats_RankMessagesMuted', 'L4DStats_RankMessagesUnmuted', 'L4DStats_RankMuteUsage', 'L4DStats_RankRose', 'L4DStats_RealismMapTimesClearFailed', 'L4DStats_RealismMapTimesClearSuccess', 'L4DStats_RescueClosetAll', 'L4DStats_RescueClosetSelf', 'L4DStats_ReviveTeammateAll', 'L4DStats_ReviveTeammateSelf', 'L4DStats_SafeRoomInfectedPenalty', 'L4DStats_SafeRoomWithDeathsReward', 'L4DStats_SettingsMute', 'L4DStats_SettingsTitle', 'L4DStats_SettingsUnmute', 'L4DStats_SinglePlayerTripleBonus', 'L4DStats_SinglePlayerTripleBonusWithDifficulty', 'L4DStats_SpecialKillAll', 'L4DStats_SpecialKillSelf', 'L4DStats_SpecialSaveSelf', 'L4DStats_SurvivalMapTimesClearFailed', 'L4DStats_SurvivalMapTimesClearSuccess', 'L4DStats_SurvivorWipePenalty', 'L4DStats_SurvivorsKilled', 'L4DStats_TankDamageRewardAll', 'L4DStats_TankDamageRewardSelf', 'L4DStats_TankKillWithDeaths', 'L4DStats_TankRockHitAll', 'L4DStats_TankRockHitSelf', 'L4DStats_TeamIncapPenaltyAll', 'L4DStats_TeamIncapPenaltySelf', 'L4DStats_TeamKillPenaltyAll', 'L4DStats_TeamKillPenaltySelf', 'L4DStats_TimeHoursMinutesSeconds', 'L4DStats_TimeMinutesSeconds', 'L4DStats_TimeSeconds', 'L4DStats_TimedMapsTitle', 'L4DStats_Top10PPMTitle', 'L4DStats_Top10Title', 'L4DStats_UnknownPlayer', 'L4DStats_WipeSurvivorsReward', 'L4DStats_WitchCrownReward', 'L4DStats_WitchKillAll', 'L4DStats_WitchKillSelf', 'L4DStats_Yes'),
}

# Frozen allowlist of pre-existing (file, subdir) missing/orphan key mismatches across split language subdirs.
LEGACY_SPLIT_SUBDIR_PARITY_ALLOWLIST: dict[tuple[str, str], tuple[tuple[str, ...], tuple[str, ...]]] = {
    ('join.phrases.txt', 'chi'): (('Join_CharacterAdminSwap', 'Join_CharacterAdminTitle', 'Join_ModelAdminItem', 'Join_ModelChoiceTitle', 'Join_ModelTargetTitle', 'Join_ModelTooLate', 'Join_NoAvailableSurvivorBot', 'Join_SurvivorBotTakeoverFailed', 'Join_SwapCharDone', 'Join_SwapCharFailed', 'Join_SwapCharInvalidState', 'Join_SwapCharMenuTitle', 'Join_SwapCharNoTargets', 'Join_SwapCharTargetUnavailable', 'Join_SwapCharTooLate'), ()),
    ('join.phrases.txt', 'jp'): (('Join_CharacterAdminSwap', 'Join_CharacterAdminTitle', 'Join_ModelAdminItem', 'Join_ModelChoiceTitle', 'Join_ModelTargetTitle', 'Join_ModelTooLate', 'Join_NoAvailableSurvivorBot', 'Join_SurvivorBotTakeoverFailed', 'Join_SwapCharDone', 'Join_SwapCharFailed', 'Join_SwapCharInvalidState', 'Join_SwapCharMenuTitle', 'Join_SwapCharNoTargets', 'Join_SwapCharTargetUnavailable', 'Join_SwapCharTooLate'), ()),
    ('join.phrases.txt', 'ko'): (('Join_CharacterAdminSwap', 'Join_CharacterAdminTitle', 'Join_ModelAdminItem', 'Join_ModelChoiceTitle', 'Join_ModelTargetTitle', 'Join_ModelTooLate', 'Join_NoAvailableSurvivorBot', 'Join_SurvivorBotTakeoverFailed', 'Join_SwapCharDone', 'Join_SwapCharFailed', 'Join_SwapCharInvalidState', 'Join_SwapCharMenuTitle', 'Join_SwapCharNoTargets', 'Join_SwapCharTargetUnavailable', 'Join_SwapCharTooLate'), ()),
    ('join.phrases.txt', 'vi'): (('Join_CharacterAdminSwap', 'Join_CharacterAdminTitle', 'Join_ModelAdminItem', 'Join_ModelChoiceTitle', 'Join_ModelTargetTitle', 'Join_ModelTooLate', 'Join_NoAvailableSurvivorBot', 'Join_SurvivorBotTakeoverFailed', 'Join_SwapCharDone', 'Join_SwapCharFailed', 'Join_SwapCharInvalidState', 'Join_SwapCharMenuTitle', 'Join_SwapCharNoTargets', 'Join_SwapCharTargetUnavailable', 'Join_SwapCharTooLate'), ()),
    ('join.phrases.txt', 'zho'): (('Join_CharacterAdminSwap', 'Join_CharacterAdminTitle', 'Join_ModelAdminItem', 'Join_ModelChoiceTitle', 'Join_ModelTargetTitle', 'Join_ModelTooLate', 'Join_NoAvailableSurvivorBot', 'Join_SurvivorBotTakeoverFailed', 'Join_SwapCharDone', 'Join_SwapCharFailed', 'Join_SwapCharInvalidState', 'Join_SwapCharMenuTitle', 'Join_SwapCharNoTargets', 'Join_SwapCharTargetUnavailable', 'Join_SwapCharTooLate'), ()),
    ('l4d_stats.phrases.txt', 'chi'): (('L4DStats_NewPlayerAllNewbieFinale', 'L4DStats_NewPlayerAllNewbieRoundSummary', 'L4DStats_NewPlayerAllNewbieSafeRoom', 'L4DStats_NewPlayerAllNewbieStatus'), ()),
    ('l4d_stats.phrases.txt', 'jp'): (('L4DStats_NewPlayerAllNewbieFinale', 'L4DStats_NewPlayerAllNewbieRoundSummary', 'L4DStats_NewPlayerAllNewbieSafeRoom', 'L4DStats_NewPlayerAllNewbieStatus'), ()),
    ('l4d_stats.phrases.txt', 'ko'): (('L4DStats_NewPlayerAllNewbieFinale', 'L4DStats_NewPlayerAllNewbieRoundSummary', 'L4DStats_NewPlayerAllNewbieSafeRoom', 'L4DStats_NewPlayerAllNewbieStatus'), ()),
    ('l4d_stats.phrases.txt', 'vi'): (('L4DStats_NewPlayerAllNewbieFinale', 'L4DStats_NewPlayerAllNewbieRoundSummary', 'L4DStats_NewPlayerAllNewbieSafeRoom', 'L4DStats_NewPlayerAllNewbieStatus'), ()),
    ('l4d_stats.phrases.txt', 'zho'): (('L4DStats_NewPlayerAllNewbieFinale', 'L4DStats_NewPlayerAllNewbieRoundSummary', 'L4DStats_NewPlayerAllNewbieSafeRoom', 'L4DStats_NewPlayerAllNewbieStatus'), ()),
    ('new_player_guide.phrases.txt', 'jp'): (('NPG_Mode_AllCharger', 'NPG_Mode_Alone', 'NPG_Mode_AnneCoop', 'NPG_Mode_AnneHappy', 'NPG_Mode_AnneHardcore', 'NPG_Mode_AnneMutation', 'NPG_Mode_AnneRealism', 'NPG_Mode_AnneShotgun', 'NPG_Mode_CampaignSolo', 'NPG_Mode_HTTraining', 'NPG_Mode_InfiniteFire', 'NPG_Mode_Not0721Community2', 'NPG_Mode_Not0721Community5', 'NPG_Mode_Not0721Community610', 'NPG_Mode_Not0721CommunityEZ', 'NPG_Mode_Not0721CommunityHimiko', 'NPG_Mode_Not0721CommunityJimen', 'NPG_Mode_Not0721CommunityMulti', 'NPG_Mode_Not0721CommunityNoobPlus', 'NPG_Mode_Not0721CoopBase', 'NPG_Mode_Not0721CoopHard', 'NPG_Mode_Not0721CoopHimiko', 'NPG_Mode_Not0721Fuckmap', 'NPG_Mode_Not0721Mutation', 'NPG_Mode_Not0721MutationEZ', 'NPG_Mode_Not0721MutationExcept', 'NPG_Mode_Not0721MutationNoobPlus', 'NPG_Mode_Not0721MutationSolo', 'NPG_Mode_Not0721RealismMiaomei', 'NPG_Mode_Not0721WTF', 'NPG_Mode_PureCommunity5', 'NPG_Mode_PureCoop', 'NPG_Mode_PureMutation', 'NPG_Mode_PureRealism', 'NPG_Mode_RealismSolo', 'NPG_Mode_WitchParty'), ()),
    ('new_player_guide.phrases.txt', 'ko'): (('NPG_Mode_AllCharger', 'NPG_Mode_Alone', 'NPG_Mode_AnneCoop', 'NPG_Mode_AnneHappy', 'NPG_Mode_AnneHardcore', 'NPG_Mode_AnneMutation', 'NPG_Mode_AnneRealism', 'NPG_Mode_AnneShotgun', 'NPG_Mode_CampaignSolo', 'NPG_Mode_HTTraining', 'NPG_Mode_InfiniteFire', 'NPG_Mode_Not0721Community2', 'NPG_Mode_Not0721Community5', 'NPG_Mode_Not0721Community610', 'NPG_Mode_Not0721CommunityEZ', 'NPG_Mode_Not0721CommunityHimiko', 'NPG_Mode_Not0721CommunityJimen', 'NPG_Mode_Not0721CommunityMulti', 'NPG_Mode_Not0721CommunityNoobPlus', 'NPG_Mode_Not0721CoopBase', 'NPG_Mode_Not0721CoopHard', 'NPG_Mode_Not0721CoopHimiko', 'NPG_Mode_Not0721Fuckmap', 'NPG_Mode_Not0721Mutation', 'NPG_Mode_Not0721MutationEZ', 'NPG_Mode_Not0721MutationExcept', 'NPG_Mode_Not0721MutationNoobPlus', 'NPG_Mode_Not0721MutationSolo', 'NPG_Mode_Not0721RealismMiaomei', 'NPG_Mode_Not0721WTF', 'NPG_Mode_PureCommunity5', 'NPG_Mode_PureCoop', 'NPG_Mode_PureMutation', 'NPG_Mode_PureRealism', 'NPG_Mode_RealismSolo', 'NPG_Mode_WitchParty'), ()),
    ('new_player_guide.phrases.txt', 'vi'): (('NPG_Mode_AllCharger', 'NPG_Mode_Alone', 'NPG_Mode_AnneCoop', 'NPG_Mode_AnneHappy', 'NPG_Mode_AnneHardcore', 'NPG_Mode_AnneMutation', 'NPG_Mode_AnneRealism', 'NPG_Mode_AnneShotgun', 'NPG_Mode_CampaignSolo', 'NPG_Mode_HTTraining', 'NPG_Mode_InfiniteFire', 'NPG_Mode_Not0721Community2', 'NPG_Mode_Not0721Community5', 'NPG_Mode_Not0721Community610', 'NPG_Mode_Not0721CommunityEZ', 'NPG_Mode_Not0721CommunityHimiko', 'NPG_Mode_Not0721CommunityJimen', 'NPG_Mode_Not0721CommunityMulti', 'NPG_Mode_Not0721CommunityNoobPlus', 'NPG_Mode_Not0721CoopBase', 'NPG_Mode_Not0721CoopHard', 'NPG_Mode_Not0721CoopHimiko', 'NPG_Mode_Not0721Fuckmap', 'NPG_Mode_Not0721Mutation', 'NPG_Mode_Not0721MutationEZ', 'NPG_Mode_Not0721MutationExcept', 'NPG_Mode_Not0721MutationNoobPlus', 'NPG_Mode_Not0721MutationSolo', 'NPG_Mode_Not0721RealismMiaomei', 'NPG_Mode_Not0721WTF', 'NPG_Mode_PureCommunity5', 'NPG_Mode_PureCoop', 'NPG_Mode_PureMutation', 'NPG_Mode_PureRealism', 'NPG_Mode_RealismSolo', 'NPG_Mode_WitchParty'), ()),
    ('new_player_guide.phrases.txt', 'zho'): (('NPG_Mode_AllCharger', 'NPG_Mode_Alone', 'NPG_Mode_AnneCoop', 'NPG_Mode_AnneHappy', 'NPG_Mode_AnneHardcore', 'NPG_Mode_AnneMutation', 'NPG_Mode_AnneRealism', 'NPG_Mode_AnneShotgun', 'NPG_Mode_CampaignSolo', 'NPG_Mode_HTTraining', 'NPG_Mode_InfiniteFire', 'NPG_Mode_Not0721Community2', 'NPG_Mode_Not0721Community5', 'NPG_Mode_Not0721Community610', 'NPG_Mode_Not0721CommunityEZ', 'NPG_Mode_Not0721CommunityHimiko', 'NPG_Mode_Not0721CommunityJimen', 'NPG_Mode_Not0721CommunityMulti', 'NPG_Mode_Not0721CommunityNoobPlus', 'NPG_Mode_Not0721CoopBase', 'NPG_Mode_Not0721CoopHard', 'NPG_Mode_Not0721CoopHimiko', 'NPG_Mode_Not0721Fuckmap', 'NPG_Mode_Not0721Mutation', 'NPG_Mode_Not0721MutationEZ', 'NPG_Mode_Not0721MutationExcept', 'NPG_Mode_Not0721MutationNoobPlus', 'NPG_Mode_Not0721MutationSolo', 'NPG_Mode_Not0721RealismMiaomei', 'NPG_Mode_Not0721WTF', 'NPG_Mode_PureCommunity5', 'NPG_Mode_PureCoop', 'NPG_Mode_PureMutation', 'NPG_Mode_PureRealism', 'NPG_Mode_RealismSolo', 'NPG_Mode_WitchParty'), ()),
    ('text.phrases.txt', 'vi'): (('Text_ArchivedAiPreset',), ()),
    ('vote.phrases.txt', 'vi'): (('Vote_AiSettingsChanged', 'Vote_ArchivedAiPreset', 'Vote_DynamicAiUnavailable'), ()),
}

LEGACY_MISSING_TKEY_ALLOWLIST: dict[tuple[str, str, str, str], int] = {
    ("optional/readyup.sp", "optional/readyup/action.inc", "Format", "CountUnReady"): 1,
}

# Runtime-generated or FileExists-guarded optional fallback translation names.
DYNAMIC_OR_CONDITIONAL_PHRASES = {
    "localizer.phrases.txt",
    "gear_transfer.phrases",
}

COMMENT_OR_STRING_RE = re.compile(
    r"//[^\n]*|/\*[\s\S]*?\*/|\"(?:\\(?:\r?\n|.)|[^\"\\])*\"|\x27(?:\\(?:\r?\n|.)|[^\x27\\])*\x27"
)
CHAT_CALL_RE = re.compile(
    r"\b([A-Za-z0-9_]*(?:PrintToChat|PrintToConsole|ReplyToCommand|ShowActivity)[A-Za-z0-9_]*)\s*\("
)
ALL_CALL_RE = re.compile(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*\(")
LITERAL_STR_ARG_RE = re.compile(r'^"([^"\\]+)"$')
COLOR_TAG_RE = re.compile(r"\{[A-Za-z0-9_#]+\}")
FORMAT_SPEC_RE = re.compile(r"%(?:[-+0# ]*\d*(?:\.\d+)?[dfsicpxXNL%])")
FORMAT_SPEC_WITH_T_RE = re.compile(r"%(?:[-+0# ]*\d*(?:\.\d+)?[dfsicpxXNLtT%])")
T_PLACEHOLDER_RE = re.compile(r"%[tT]")
ESCAPE_SEQ_RE = re.compile(r"\\(?:x[0-9A-Fa-f]{2}|[ntr\\\"\x27])")
CJK_RE = re.compile(r"[\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]")
WORD_RE = re.compile(r"[A-Za-z]{2,}")

INCLUDE_RE = re.compile(r'^\s*#(?:include|tryinclude)\s+([<"])([^>"]+)[>"]', re.MULTILINE)
DEFINE_STR_RE = re.compile(
    r'^\s*#define\s+([A-Za-z_][A-Za-z0-9_]*)\s+"([^"]+)"', re.MULTILINE
)
CONST_STR_RE = re.compile(
    r'(?:char|String:)\s*([A-Za-z_][A-Za-z0-9_]*)\s*(?:\[[^\]]*\])?\s*=\s*"([^"]+)"'
)
LOAD_TRANSLATIONS_CALL_RE = re.compile(r"\bLoadTranslations\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)")
FUNC_HEADER_RE = re.compile(
    r"\b([A-Za-z_][A-Za-z0-9_]*)[ \t]*\([ \t]*(?:const[ \t]+)?(?:char|String:)(?:\[\])?[ \t]*([A-Za-z_][A-Za-z0-9_]*)(?:\[\])?[ \t]*\)[ \t\r\n]*\{"
)
TFMT_LITERAL_RE = re.compile(r'"[^"\n]*%[tT][^"\n]*"')
PARAM_DECL_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*(?:\[\s*\])?\s+[A-Za-z_]")
EXCLUDED_T_FUNCS = frozenset({"FormatTime", "SQL_FormatQuery", "FormatNativeString"})
SPLIT_PARITY_SUBDIRS = ("chi", "jp", "ko", "vi", "zho")
C_PRINTF_IN_PHRASE_RE = re.compile(r"(?:^|[^%])(?:%%)*(%(?:[-+0# ]*\d*(?:\.\d+)?)[sdfuxX])")
PHRASE_PLACEHOLDER_RE = re.compile(r"\{([1-9]\d*)\}")
FMT_DECL_ITEM_RE = re.compile(r"\{(\d+)\s*:")


NON_NEWLINE_RE = re.compile(r"[^\n]")


def line_number(text: str, offset: int) -> int:
    return text.count("\n", 0, offset) + 1


def strip_and_mask(text: str) -> tuple[str, str]:
    """Single-pass comment stripping (clean) and comment+string masking (code)."""
    clean_parts: list[str] = []
    code_parts: list[str] = []
    last = 0
    for m in COMMENT_OR_STRING_RE.finditer(text):
        s, e = m.span()
        if s > last:
            chunk = text[last:s]
            clean_parts.append(chunk)
            code_parts.append(chunk)
        tok = m.group(0)
        masked = NON_NEWLINE_RE.sub(" ", tok)
        if tok.startswith("/"):
            clean_parts.append(masked)
            code_parts.append(masked)
        else:
            clean_parts.append(tok)
            code_parts.append(masked)
        last = e
    if last < len(text):
        tail = text[last:]
        clean_parts.append(tail)
        code_parts.append(tail)
    return "".join(clean_parts), "".join(code_parts)


def strip_comments(text: str) -> str:
    """Replace // and /* */ comments with spaces while keeping newlines and strings."""
    return strip_and_mask(text)[0]


def iter_string_literals(text: str) -> tuple[str, ...]:
    """Return double-quoted string literal contents while skipping char literals."""
    return tuple(
        m.group(0)[1:-1]
        for m in COMMENT_OR_STRING_RE.finditer(text)
        if m.group(0).startswith('"')
    )


def extract_paren_args(text: str, open_paren_end: int) -> tuple[str, int]:
    depth = 1
    i = open_paren_end
    n = len(text)
    in_quote: str | None = None
    while i < n and depth > 0:
        ch = text[i]
        if in_quote:
            if ch == "\\":
                i += 2
                continue
            if ch == in_quote:
                in_quote = None
        else:
            if ch in ('"', "\x27"):
                in_quote = ch
            elif ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    return text[open_paren_end:i], i
        i += 1
    return text[open_paren_end:], n


def split_top_level_args(args_str: str) -> list[str]:
    out: list[str] = []
    buf: list[str] = []
    depth = 0
    in_quote: str | None = None
    i = 0
    n = len(args_str)
    while i < n:
        ch = args_str[i]
        if in_quote:
            buf.append(ch)
            if ch == "\\" and i + 1 < n:
                buf.append(args_str[i + 1])
                i += 2
                continue
            if ch == in_quote:
                in_quote = None
        else:
            if ch in ('"', "\x27"):
                in_quote = ch
                buf.append(ch)
            elif ch in "([{":
                depth += 1
                buf.append(ch)
            elif ch in ")]}":
                depth = max(0, depth - 1)
                buf.append(ch)
            elif ch == "," and depth == 0:
                out.append("".join(buf).strip())
                buf = []
                i += 1
                continue
            else:
                buf.append(ch)
        i += 1
    if buf or out:
        out.append("".join(buf).strip())
    return out


def is_function_declaration(clean_text: str, fn_start: int, close_paren: int) -> bool:
    """Return True if fn(...) looks like a function definition/prototype rather than a call."""
    after = clean_text[close_paren + 1 :].lstrip()
    if after.startswith("{"):
        return True
    stmt_start = max(
        clean_text.rfind(";", 0, fn_start),
        clean_text.rfind("{", 0, fn_start),
        clean_text.rfind("}", 0, fn_start),
    ) + 1
    prefix = clean_text[stmt_start:fn_start].strip()
    if re.match(r"^(?:public|stock|static|native|forward|void|bool|int|Action)\b", prefix):
        return True
    return False


def has_natural_language(literal: str) -> bool:
    cleaned = COLOR_TAG_RE.sub("", literal)
    cleaned = FORMAT_SPEC_RE.sub("", cleaned)
    cleaned = ESCAPE_SEQ_RE.sub("", cleaned)
    return bool(CJK_RE.search(cleaned) or WORD_RE.search(cleaned))


def has_mixed_t_natural_language(literal: str) -> bool:
    return has_natural_language(T_PLACEHOLDER_RE.sub("", literal))


def parse_phrase_kv(path: Path) -> dict[str, dict[str, str]]:
    text = path.read_text(encoding="utf-8-sig", errors="replace")
    tokens: list[tuple[str, str]] = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch in " \t\r\n":
            i += 1
        elif text.startswith("//", i):
            end = text.find("\n", i + 2)
            i = n if end == -1 else end + 1
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            i = n if end == -1 else end + 2
        elif ch in "{}":
            tokens.append(("BRACE", ch))
            i += 1
        elif ch == '"':
            j = i + 1
            buf: list[str] = []
            while j < n:
                if text[j] == "\\" and j + 1 < n:
                    buf.append(text[j + 1])
                    j += 2
                    continue
                if text[j] == '"':
                    j += 1
                    break
                buf.append(text[j])
                j += 1
            tokens.append(("STR", "".join(buf)))
            i = j
        else:
            j = i
            while j < n and text[j] not in ' \t\r\n{}"':
                if text.startswith("//", j):
                    break
                j += 1
            tokens.append(("STR", text[i:j]))
            i = j

    idx = 0

    def parse_block() -> dict:
        nonlocal idx
        out: dict = {}
        while idx < len(tokens):
            kind, val = tokens[idx]
            if kind == "BRACE" and val == "}":
                idx += 1
                return out
            if kind == "STR":
                idx += 1
                if idx < len(tokens) and tokens[idx] == ("BRACE", "{"):
                    idx += 1
                    out[val] = parse_block()
                elif idx < len(tokens) and tokens[idx][0] == "STR":
                    out[val] = tokens[idx][1]
                    idx += 1
            else:
                idx += 1
        return out

    root_kv = parse_block()
    phrases = root_kv.get("Phrases")
    if phrases is None:
        phrases = next(
            (v for k, v in root_kv.items() if k.lower() == "phrases" and isinstance(v, dict)),
            {},
        )
    return phrases if isinstance(phrases, dict) else {}


def validate_phrase_entries(
    fn: str,
    sub_name: str,
    kv: dict[str, dict[str, str]],
    root_kv: dict[str, dict[str, str]],
    errs: list[str],
) -> None:
    """Validate C printf specifiers and {N} vs root #format in one phrase file."""
    for key, block in sorted(kv.items()):
        if not isinstance(block, dict):
            continue
        root_block = root_kv.get(key) if isinstance(root_kv.get(key), dict) else {}
        root_fmt_decl = str(root_block.get("#format", ""))
        root_fmt_nums = {int(x) for x in FMT_DECL_ITEM_RE.findall(root_fmt_decl)}
        allowed_c_tags = LEGACY_PHRASE_C_FMT_ALLOWLIST.get((fn, key), ())
        for lang, val in sorted(block.items()):
            if lang == "#format" or not isinstance(val, str):
                continue
            m_cfmt = C_PRINTF_IN_PHRASE_RE.search(val)
            if m_cfmt and f"{sub_name}:{lang}" not in allowed_c_tags:
                errs.append(
                    f"translation {sub_name}/{fn} key {key!r} ({lang}) uses C printf specifier "
                    f"{m_cfmt.group(1)!r}; use #format + {{N}} placeholders"
                )
            used_nums = {int(x) for x in PHRASE_PLACEHOLDER_RE.findall(val)}
            missing_fmt = sorted(used_nums - root_fmt_nums)
            if missing_fmt and (fn, sub_name, key, lang) not in LEGACY_PHRASE_FORMAT_MISMATCH_ALLOWLIST:
                errs.append(
                    f"translation {sub_name}/{fn} key {key!r} ({lang}) uses placeholder(s) "
                    f"{missing_fmt} missing from root #format {root_fmt_decl!r}"
                )


def check_phrase_file(
    phrase_name: str,
    cache: dict[str, tuple[list[str], set[str]]],
    subdir_names: tuple[str, ...] = (),
) -> tuple[list[str], set[str]]:
    fn = phrase_name if phrase_name.endswith(".txt") else f"{phrase_name}.txt"
    if fn in cache:
        return cache[fn]

    errs: list[str] = []
    default_path = TRANSLATIONS_ROOT / fn
    chi_path = TRANSLATIONS_ROOT / "chi" / fn

    if not default_path.is_file():
        errs.append(f"missing default translation file addons/sourcemod/translations/{fn}")
        cache[fn] = (errs, set())
        return cache[fn]

    en_kv = parse_phrase_kv(default_path)
    chi_exists = chi_path.is_file()
    chi_kv = parse_phrase_kv(chi_path) if chi_exists else {}

    en_keys = {k for k, v in en_kv.items() if isinstance(v, dict) and "en" in v}
    inline_chi_keys = {k for k, v in en_kv.items() if isinstance(v, dict) and "chi" in v}
    allowed_inline_chi = set(LEGACY_INLINE_CHI_ALLOWLIST.get(fn, ()))
    if chi_exists:
        bad_inline = sorted(inline_chi_keys - allowed_inline_chi)
        if bad_inline:
            errs.append(
                f"translation file {fn} embeds inline 'chi' while chi/{fn} exists: {bad_inline[:5]}"
            )
        chi_keys = {k for k, v in chi_kv.items() if isinstance(v, dict) and "chi" in v}
        chi_keys |= inline_chi_keys & allowed_inline_chi
    else:
        chi_keys = inline_chi_keys

    all_keys = set(en_kv.keys()) | set(chi_kv.keys())

    if not en_keys:
        errs.append(f"translation file {fn} has no 'en' phrase keys")
    missing_chi = sorted(en_keys - chi_keys)
    missing_en = sorted(chi_keys - en_keys)
    if missing_chi:
        errs.append(
            f"translation file {fn} missing chi keys ({len(missing_chi)}): {missing_chi[:5]}"
        )
    if missing_en:
        errs.append(
            f"translation file {fn} missing en keys ({len(missing_en)}): {missing_en[:5]}"
        )

    validate_phrase_entries(fn, "root", en_kv, en_kv, errs)
    for sub in subdir_names:
        sub_path = TRANSLATIONS_ROOT / sub / fn
        if not sub_path.is_file():
            continue
        sub_kv = chi_kv if (sub == "chi" and chi_exists) else parse_phrase_kv(sub_path)
        validate_phrase_entries(fn, sub, sub_kv, en_kv, errs)
        if sub in SPLIT_PARITY_SUBDIRS:
            sub_keys = {k for k, v in sub_kv.items() if isinstance(v, dict) and sub in v}
            allowed_miss, allowed_extra = LEGACY_SPLIT_SUBDIR_PARITY_ALLOWLIST.get(
                (fn, sub), ((), ())
            )
            new_miss = sorted((en_keys - sub_keys) - set(allowed_miss))
            new_extra = sorted((set(sub_kv.keys()) - set(en_kv.keys())) - set(allowed_extra))
            if new_miss:
                errs.append(
                    f"translation subdir {sub}/{fn} missing keys ({len(new_miss)}): {new_miss[:5]}"
                )
            if new_extra:
                errs.append(
                    f"translation subdir {sub}/{fn} has orphan keys ({len(new_extra)}): {new_extra[:5]}"
                )

    cache[fn] = (errs, all_keys)
    return cache[fn]


def find_load_wrappers(code_text: str) -> tuple[set[str], set[str]]:
    """Find wrapper functions taking a translation string param and forwarding to LoadTranslations."""
    wrappers: set[str] = set()
    wrapper_params: set[str] = set()
    if "LoadTranslations(" not in code_text:
        return wrappers, wrapper_params
    n = len(code_text)
    for m in FUNC_HEADER_RE.finditer(code_text):
        fn_name, param_name = m.group(1), m.group(2)
        depth = 1
        i = m.end()
        while i < n and depth > 0:
            ch = code_text[i]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
            i += 1
        body = code_text[m.end() : i]
        for call in LOAD_TRANSLATIONS_CALL_RE.finditer(body):
            if call.group(1) == param_name:
                wrappers.add(fn_name)
                wrapper_params.add(param_name)
                break
    return wrappers, wrapper_params


def extract_t_phrase_keys(clean_text: str, code_text: str) -> list[tuple[str, str, int]]:
    """Extract (func_name, literal_phrase_key, line_no) for direct %t/%T formatting calls."""
    if "%t" not in clean_text and "%T" not in clean_text:
        return []
    found: list[tuple[str, str, int]] = []
    for m in ALL_CALL_RE.finditer(code_text):
        fn = m.group(1)
        if fn in EXCLUDED_T_FUNCS:
            continue
        args_str, close_p = extract_paren_args(clean_text, m.end())
        if "%t" not in args_str and "%T" not in args_str:
            continue
        if is_function_declaration(code_text, m.start(), close_paren=close_p):
            continue
        parts = split_top_level_args(args_str)
        for idx, part in enumerate(parts):
            fmt_m = LITERAL_STR_ARG_RE.match(part)
            if not fmt_m:
                continue
            fmt = fmt_m.group(1)
            specs = [s for s in FORMAT_SPEC_WITH_T_RE.findall(fmt) if s != "%%"]
            if specs and specs[0] in ("%t", "%T") and idx + 1 < len(parts):
                key_m = LITERAL_STR_ARG_RE.match(parts[idx + 1])
                if key_m and not key_m.group(1).startswith("#"):
                    found.append((fn, key_m.group(1), line_number(clean_text, m.start())))
    return found


def collect_active_files() -> list[Path]:
    files: list[Path] = []
    for path in sorted(SOURCE_ROOT.rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        if path.suffix not in (".sp", ".inc"):
            continue
        rel = path.relative_to(SOURCE_ROOT).as_posix()
        if rel.startswith(EXCLUDED_PREFIXES):
            continue
        files.append(path.resolve())
    return files


def main() -> int:
    violations: list[str] = []
    files = collect_active_files()
    src_resolved = SOURCE_ROOT.resolve()
    rel_map = {p.relative_to(src_resolved).as_posix(): p for p in files}

    search_prefixes = (
        "",
        "include/",
        "extend/",
        "optional/",
        "optional/AnneHappy/",
        "include/multicolors/",
        "include/ripext/",
    )

    def resolve_inc(cur_rel: str, kind: str, inc: str) -> str | None:
        cur_dir = os.path.dirname(cur_rel)
        cands: list[str] = []
        if kind == '"':
            base = os.path.normpath(os.path.join(cur_dir, inc)).replace("\\", "/")
            cands.append(base)
            if not inc.endswith((".inc", ".sp")):
                cands.append(base + ".inc")
        for pfx in search_prefixes:
            base = os.path.normpath(os.path.join(pfx, inc)).replace("\\", "/")
            cands.append(base)
            if not inc.endswith((".inc", ".sp")):
                cands.append(base + ".inc")
        for cand in cands:
            if cand in rel_map:
                return cand
        return None

    clean_map: dict[str, str] = {}
    code_map: dict[str, str] = {}
    incs_map: dict[str, list[str]] = {}
    defs_map: dict[str, dict[str, str]] = {}
    has_t_map: dict[str, bool] = {}
    t_keys_map: dict[str, list[tuple[str, str, int]]] = {}
    wrapper_names = {"LoadTranslations"}
    wrapper_params_by_file: dict[str, set[str]] = {}
    included_sp: set[str] = set()

    # Pass 1: parse files & discover custom LoadTranslations wrappers
    for rel, path in rel_map.items():
        raw = path.read_text(encoding="utf-8", errors="replace")
        clean, code = strip_and_mask(raw)
        clean_map[rel] = clean
        code_map[rel] = code
        w_names, w_params = find_load_wrappers(code)
        wrapper_names |= w_names
        wrapper_params_by_file[rel] = w_params

    load_call_re = re.compile(
        r"\b(?:" + "|".join(re.escape(w) for w in sorted(wrapper_names)) + r")\s*\("
    )
    loads_map: dict[str, list[tuple[str, bool]]] = {}
    legacy_counts: Counter[tuple[str, str, tuple[str, ...]]] = Counter()
    mixed_counts: Counter[tuple[str, str, str]] = Counter()
    missing_tkey_counts: Counter[tuple[str, str, str, str]] = Counter()

    # Pass 2: check chat/command-reply functions and extract metadata for compilation units
    for rel, clean in clean_map.items():
        code = code_map[rel]
        incs: list[str] = []
        for m in INCLUDE_RE.finditer(clean):
            tgt = resolve_inc(rel, m.group(1), m.group(2))
            if tgt is not None:
                incs.append(tgt)
                if tgt.endswith(".sp"):
                    included_sp.add(tgt)
        incs_map[rel] = incs

        defs = dict(DEFINE_STR_RE.findall(clean))
        defs.update(CONST_STR_RE.findall(clean))
        defs_map[rel] = defs

        loads: list[tuple[str, bool]] = []
        for m in load_call_re.finditer(code):
            fn_name = code[m.start() : m.end()].split("(", 1)[0].strip()
            arg, close_p = extract_paren_args(clean, m.end())
            arg = arg.strip()
            if is_function_declaration(code, m.start(), close_paren=close_p):
                continue
            if not arg and fn_name != "LoadTranslations":
                continue
            if PARAM_DECL_RE.match(arg):
                continue
            is_wrapper_forward = arg in wrapper_params_by_file[rel]
            loads.append((arg, is_wrapper_forward))
        loads_map[rel] = loads

        has_t_map[rel] = any(
            TFMT_LITERAL_RE.search(clean_ln) and "FormatTime" not in code_ln
            for clean_ln, code_ln in zip(clean.splitlines(), code.splitlines())
        )
        t_keys_map[rel] = extract_t_phrase_keys(clean, code)

        # Check all *PrintToChat*, *ReplyToCommand*, *ShowActivity* calls
        for m in CHAT_CALL_RE.finditer(code):
            fn = m.group(1)
            if fn in PHRASE_KEY_WRAPPERS:
                continue
            args, close_p = extract_paren_args(clean, m.end())
            if is_function_declaration(code, m.start(), close_paren=close_p):
                continue
            literals = iter_string_literals(args)
            t_literals = [lit for lit in literals if "%t" in lit or "%T" in lit]
            ln = line_number(clean, m.start())
            if t_literals:
                for lit in t_literals:
                    if not has_mixed_t_natural_language(lit):
                        continue
                    mixed_key = (rel, fn, lit)
                    if mixed_key in LEGACY_MIXED_T_ALLOWLIST:
                        mixed_counts[mixed_key] += 1
                        if mixed_counts[mixed_key] <= LEGACY_MIXED_T_ALLOWLIST[mixed_key]:
                            continue
                    violations.append(
                        f"{rel}:{ln}: mixed %t/%T with hardcoded text in {fn}(): {lit!r}"
                    )
                continue

            if not any(has_natural_language(lit) for lit in literals):
                continue
            key = (rel, fn, literals)
            if key in LEGACY_CHAT_ALLOWLIST:
                legacy_counts[key] += 1
                if legacy_counts[key] <= LEGACY_CHAT_ALLOWLIST[key]:
                    continue
            violations.append(
                f"{rel}:{ln}: unlocalized {fn}() string without %t/%T: {literals[0]!r}"
            )

    # Pass 3: verify every .sp compilation unit using %t/%T loads valid en/chi translations
    phrase_subdirs = tuple(sorted(p.name for p in TRANSLATIONS_ROOT.iterdir() if p.is_dir())) if TRANSLATIONS_ROOT.is_dir() else ()
    phrase_cache: dict[str, tuple[list[str], set[str]]] = {}
    checked_phrases: set[str] = set()

    for rel in sorted(rel_map):
        if not rel.endswith(".sp") or rel in included_sp:
            continue
        visited: set[str] = set()
        stack = [rel]
        unit_has_t = False
        unit_defs: dict[str, str] = {}
        unit_loads: list[tuple[str, str, bool]] = []
        unit_t_keys: list[tuple[str, str, str, int]] = []

        while stack:
            cur = stack.pop()
            if cur in visited or cur not in clean_map:
                continue
            visited.add(cur)
            unit_has_t = unit_has_t or has_t_map[cur]
            unit_defs.update(defs_map[cur])
            unit_loads.extend((cur, arg, is_fwd) for arg, is_fwd in loads_map[cur])
            unit_t_keys.extend((cur, fn, k, ln) for fn, k, ln in t_keys_map[cur])
            stack.extend(incs_map[cur])

        resolved_names: list[str] = []
        real_calls = 0
        for cur_rel, arg, is_fwd in unit_loads:
            if is_fwd:
                continue
            real_calls += 1
            if arg.startswith('"') and arg.endswith('"'):
                resolved_names.append(arg[1:-1])
            elif arg in unit_defs:
                resolved_names.append(unit_defs[arg])
            else:
                violations.append(
                    f"{rel}: unresolved LoadTranslations({arg}) in {cur_rel}"
                )

        if unit_has_t and real_calls == 0:
            violations.append(
                f"{rel}: uses %t/%T translation format without calling LoadTranslations()"
            )

        is_dynamic_unit = any(name in DYNAMIC_OR_CONDITIONAL_PHRASES for name in resolved_names)
        unit_phrase_keys: set[str] = set()
        for name in resolved_names:
            if name in DYNAMIC_OR_CONDITIONAL_PHRASES:
                continue
            checked_phrases.add(name)
            errs, keys = check_phrase_file(name, phrase_cache, phrase_subdirs)
            unit_phrase_keys |= keys
            for err in errs:
                violations.append(f"{rel}: {err}")

        if not is_dynamic_unit and real_calls > 0:
            for cur_rel, fn, key_name, ln in unit_t_keys:
                if key_name in unit_phrase_keys:
                    continue
                allow_key = (rel, cur_rel, fn, key_name)
                if allow_key in LEGACY_MISSING_TKEY_ALLOWLIST:
                    missing_tkey_counts[allow_key] += 1
                    if missing_tkey_counts[allow_key] <= LEGACY_MISSING_TKEY_ALLOWLIST[allow_key]:
                        continue
                violations.append(
                    f"{rel}: {cur_rel}:{ln}: {fn}() references missing translation key {key_name!r}"
                )

    # Also verify all existing translation/*.txt files maintain en/chi parity
    for default_txt in sorted(TRANSLATIONS_ROOT.glob("*.txt")):
        errs, _ = check_phrase_file(default_txt.name, phrase_cache, phrase_subdirs)
        for err in errs:
            violations.append(f"translations/{default_txt.name}: {err}")

    if violations:
        print("Chat translation policy violations:", file=sys.stderr)
        for v in violations:
            print(f"  {v}", file=sys.stderr)
        return 1

    print(
        f"Chat translation policy passed ({len(files)} active files, "
        f"{len(checked_phrases)} referenced phrase files, en/chi parity verified)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
