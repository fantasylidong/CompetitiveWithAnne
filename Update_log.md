# **L4D2 AnneHappy Rework Update log**
# **L4D2 AnneHappy Rework 更新记录**

## **更新记录:**

### ** 2022年11月更新记录**
#### 前言
新插件包的目的是为了更快的获取上游更新，降低我的维护成本，当第一版本插件完成后，我的更新就只需要更新特感等功能性插件
其他的插件来源于上游的更新，可以更专注于**摸鱼**
社区插件的更新能够得到马上的同步
#### 插件更新记录
- ai_tank2.sp 增加了梯子检测功能，并且删除了tank后退动作的连跳处理，修复了tank可能会纵云梯大跳的问题
- ai_jockey_new.sp 修复了猴子被推后马上就能通过使用跳跃功能来恢复重新使用技能导致的问题
- infected_control.smx 将5种模式的4种刷特合并为1个插件处理，
					   适配目标选择插件，选择生还者构建刷特坐标系的时候不能选目标已满的玩家
					   特感的生成顺序改为由队列进行处理，解决一波可能刷同样的特感[主要是boomer和spitter]的问题
					   原来的射线刷特方法取消，改为获取"logic_script"的值来判断[也还是射线处理，但是效率比原来快，而且效果更好]
					   检测env_physics_blocker的阻拦属性，原来不能生成的地方现在很大可能也能生成了
					   射线类型改变，由MASK_NPCSOLID_BRUSHONLY类型更改为MASK_PLAYERSOLID，能最大程度上增加可刷特位置
					   修复原来刷特IsPlayerStuck的射线过滤器的bug，会导致新版插件把射线改为MASK_PLAYERSOLID后导致的卡在新加的物件上
					   倒地玩家的视线不会影响特感的传送(相当于倒地生还视线不如狗）
					   增加最大刷特距离的控制
- server.smx 分开为2个插件join.smx 和 server.smx，其中join.smx主要处理加入游戏后换队的问题，server.smx处理Anne等模式下特殊的一些功能
- l4d_target_override.smx 升级为最新版本，增加了targeted功能，能限制生还者被选为目标的数量
- SI_Target_limit.smx 目标选择插件适配新版l4d_target_override插件，自动控制控制型特感选相同生还者为目标的数量
- vote.smx 投票cfg插件增加cvar来控制投票文件
- l4d2_Anne_stuck_tank_teleport.smx 救援关不启用跑男惩罚
- text.smx插件会进行Cvar的检测，一次来避免插件加载顺序导致的无法启动的问题
- rpg.smx 增加皮肤功能，且增加自动检测依赖启用不同功能的能力,修复关闭帽子无法保存到数据库的问题
- specrates, hextags, rpg, l4d_hats,l4d2_item_hint.smx ,veterans增加检测积分插件的功能，没有积分插件也不影响使用
- l4d2_weapon_attributes.smx 增加霰弹枪装填速度的Cvar控制，需要WeaponHandling作为前置插件(加载顺序无影响)
- 对抗插件全部更新最新版本，部分插件改用i18n汉化，英语汉语翻译都有(具体汉化插件和i18n汉化请看项目)
- AnneHappy、AnneHappyPlus枪械uzi削弱
当前版本武器伤害具体如下
[AnneHappy](https://github.com/fantasylidong/CompetitiveWithAnne/blob/master/cfg/vote/weapon/AnneHappy.cfg)
[AnneHappyPlus](https://github.com/fantasylidong/CompetitiveWithAnne/blob/master/cfg/vote/weapon/AnneHappyPlus.cfg)
[ZoneMod](https://github.com/fantasylidong/CompetitiveWithAnne/blob/master/cfg/vote/weapon/zonemod.cfg)

#### 一些重要特感和生还数据：
生还者速度：220
坦克速度： 225
坦克连跳加速度： 60
坦克停止距离： 135
坦克近战攻击距离： 75
小僵尸数量：z_common_limit 24 (大于原AnneHappy的21只，小于zonemod的30只）
被胖子喷产生的小僵尸数量： 1个 13 2个 25 3个35 4个45
尸潮发生时同时存在的小僵尸数量： 45 （大于原AnneHappy的50只，小于zonemod的50只）
其他不太重要数据请在对应模式的shared_cvars.cfg文件
特感增强的数据在对应模式的shared_settings.cfg文件

#### 性能问题
当前刷特版本不多人运动情况下，开20T服务器依旧在90帧以上，最小帧1%也在60帧以上
但是一旦超过4人，20T根本就无法稳定了，8人运动基本在12~14T能基本在90帧以上，最小帧1%在50以上
以上性能测试为r5 3900x 测试，云服高特情况可能还要打个7折起步
综上，正常情况下刷特应该已经不成为性能瓶颈，6人运动腾讯轻量云服12t基本达到瓶颈（预估）

#### 结论
目前版本的难度还是相当大的，4特带一个新手的压力都不小，5特带一个新手难度就比较大了，6特带一个新手不靠卡克基本很难通过c2
所以建议新手玩家多玩玩4，5特之后再去6特混野
各个服主也可以根据自己喜好设置不同的难度，大部分的都可以通过控制Cvar来控制难度
部分可能需要源码的，所有源码也已经开源，其中AnneHappy为主的插件在scripts/AnneHappy/文件夹
拓展性为主的插件在scripts/extend/文件夹
如果发现有问题，请发issue

### 2022年11月6日更新记录
#### 刷特插件infected_control.smx
- 修改传送时生成位置错误的逻辑
- 增加sdkcalls限制[默认5个]，这个参数很多特的时候消耗比较大，谨慎添加更多！这个代表最多5只特感可以进入传送找位流程，以后可能不会单独用sdkcall处理传送，会先处死，然后进入传送队列，放到ongameframe中处理
#### ai_tank_2.smx插件
- tank插件优化了梯子处理逻辑，将在生还者出安全区的时候遍历所有entity找到所有梯子实体，保存好梯子的起始位置，去除高度的影响下来判断距离，距离小于150的就处在梯子附近，tank将无法锁定视角
#### l4d2_Anne_stuck_tank_teleport插件
- 新版本的可见函数对于tank无效，改回原来的逻辑
#### 结构优化
- 多人模式将共用annehappy模式的shared_cvar.cfg和shared_plugins.cfg
- 单人模式将共用alone模式的map_cvar
- 卸载大部分annehappy不需要的插件
- server的网络参数设置将只应用与annehappy比赛模式，对抗的网络参数强制使用cfg/confogl_rates.cfg文件，对抗原来的gamemode参数已经加到confogl_personalize.cfg，原来的对抗模式参数anne.vpk基本已经删除完
#### 特感加智插件
- 特感处于stargger状态下不进行操作
#### server_name插件
- 服务器名插件模式检测更改为对l4d_ready_cfg_name cvar的检测，不再使用sv_tags处理，适配对抗的readyup插件名字设置
#### join插件
- 增加了服务器核心插件自动更新功能，不过还是建议多看看插件包是不是有更新
#### 插件汉化
- 不少插件增加汉化显示
#### 地图修改
- 部分同步上游地图参数导致牢房减弱，修改回来
#### confoglcompmod.smx
- 防打服狗，我在这个插件增加了平时服务器默认隐藏的参数，有人加载模式后就会删除隐藏，如果高防服务器可以修改源码重新编译一下，等打服狗死了我会用自动更新把这个插件修改为正常
- 还有一些小修复，具体看[commit log](https://github.com/fantasylidong/CompetitiveWithAnne/commits/master)
#### advertisement.smx
- 不同模式的广告文本加载不同
#### vote.cfg
- 支持不同模式选用不同的投票cfg文件

### 2022年11月10日更新记录
#### 刷特插件infected_control.smx
- 修复刷特插件传送出现问题
#### ai_tank_2.smx插件
- 修复delete handle产生的报错
- 修改梯子检测方式
#### survivor_mvp
- 删除团灭更换模式
#### userhook.smx
- 拓展测试插件增减usermessage hook 插件
#### confoglcompmod.smx
- 已经取消隐藏的处理
还有一些小修复，具体看[commit log](https://github.com/fantasylidong/CompetitiveWithAnne/commits/master)
#### versus_coop_mode.smx
对抗模式玩战役，完美修复，谢谢[钵钵鸡大佬](https://github.com/umlka/) 倾力支持
PS：这种处理方式相比原来的换成写实处理有以下几点好处
- 永远是对抗模式地图，比如c5m3会一直是pathA，而且对抗的梯子或者nav修复都存在
- hunter的属性会为对抗属性，原来的改为写实处理第二回合会导致hunter变为战役属性，会使hunter特别难爆
- 可以更改回合重启时间，加快坐牢速度（建议改为1，太低了玩家能在包被删除前偷包）
- 回合结算时能看到整章节的数据，谁偷懒一目了然


### 2022年11月17日更新记录
#### 刷特插件infected_control.smx
- 修复一个位置多刷引起的刷很多同种类特感问题，跑男针对模式
#### hitstatic survivor_mvp l4d_stats
- 更改灭团处理方式，新的versus_coop_mode引起
#### l4d2_script_hud 插件
- 如果tank或者witch不生成，不显示他的进度为固定，而是直接不显示，Static改为固定，进度加上%分号
#### ai_jockey_new更新
- 进攻性更强
#### ai_hunter_new更新
- 顺便可以开启无蓄力hunter
#### join插件
- 增加自动更新插件开关
#### SI_Target_limit
- 适配刷特插件的跑男针对
#### L4D2 Weapon Attributes
- 同步上游更新，去除l4d2_smg_reload_tweak.smx
#### 其他 
- 救援关全部关闭流程克，只启用第一个事件克，三方图使用server插件更改，同步上游fix更新，单人模式传送时间改为默认3秒

### 2022年11月30日更新记录
#### mapinfo更改
- 官图增加很多阴间位置tank的流程ban，同步上游对抗的map和stripper更新
#### ai_jockey_2
- 猴子更改为树树子猴子2.0，修了一点bug，削弱了猴子一部分属性
#### ai_boomer_2
- 胖子更改为树树子胖子2.0
#### specrates
- 修复4人旁观情况下30w积分玩家没有100tick旁观问题
#### l4d2_stats
- 修复因提出特感导致的ht血量错误的问题
#### server
- 增加团灭次数显示
#### rpg
- 恢复因新版coop_base_versus模式引起的每回合白嫖资格消失，增加被黑伤害显示插件
#### l4d_boss_vote
- tank位置投票增加限制，8特以下需要团灭5次才能投票（管理员免疫）
#### infected_control
- 刷特插件传送距离改为动态的，防止部分地方600距离找不到刷新位置导致刷特进程卡住

### 2022年12月8日更新记录

#### infected_control插件
- 删除传送最小距离Convar，传送最小距离和生成最小距离一样，为了增加传送进程的特感生成速度，把特感传送当前距离改为每tick增加20距离快速找位置(生成为每tick增加5距离）
- 增加一个Native（float GetNextSpawnTime()），提供下一次特感生成时间，方便其他插件调用
- 修复1vht和witchparty模式可能少特的问题

#### text插件
- 适配新版infected_control插件，增加狡猾tank的开启关闭显示

#### join插件
- 增加踢出家庭共享账户的功能，需要SteamWorks拓展
- 增加大厅自动删除的Convar

#### specrates插件
- 修改旁观插件的分数插件依赖处理不正确的问题

#### ai_jockey_2插件
- 修改jocker2的一些设置，减低向后跳概率，增加高跳概率

#### l4d_boss_vote插件
- 修复9特以上无法投票的功能

#### 其他
- 增加大量对抗插件的i18n翻译

### 2022年12月15日更新记录
#### infected_control插件
- 特感进度在生还者前或者和最近可移动生还者很近（小于特感生成距离）都不传送
- 确认为跑男的距离由1000更改为1200，更改刷特插件踢出死亡特感方式（感谢树树子）
- 跑男增加一个判定条件，最远那个人如果超过所有特感大于1200也会开启跑男模式
- 跑男模式下只要没被看到就能传送
- 传送检测函数增加限制，必须隔生还者超过或者位置在于最远生还者后方才可以使用
- 刷特不允许在CHECKPOINT的nav属性里刷

#### ai_jockey_2插件
- 同步上游更新并修改合理设置

#### l4d_stats 插件
- 地图记录功能数据库新增5列，分别是sinum(特感数量), sitime(特感生成时间), mode(1 Anne 2 WitchParty 3 AllCharger 4 Alone 5 1vht), usebuy(1用了商店, 0没用商店), anneversion 完成使用的Anne版本
- 未开局团灭不扣分
- 有效检查更改为rpg插件的native

#### rpg插件
- 增加一个forward，如果有玩家b数小于500发出
- 增加2个native，方便其他插件查看用户属性和全局属性

#### L4d2-Si-Push-When-Spawn
- 测试一个插件，特感生成在高出跳出来

#### 1v1 1vai
- 1v1插件支持pve模式，1vai删除无关代码

#### specrates
specrates插件增加一个convar设置100tick旁观人数 vote插件增加限制旁观tick投票

#### l4d2_tank_announce
l4d2_tank_announce增大tank生成时的声音

#### join插件
- 更新链接控制Cvar更改为0-4，0为不自动更新

#### survivor_mvp
- 友伤出安全门清空
- join插件增加一个convar控制大厅属性，默认不开启

#### ai_tank_2
- 增加狡猾tank，tank会在特感生成前8秒内才会压制，和消耗冲突

#### punch_angle
- 枪械抖动增加rpg属性限制，也是通过rpg插件的native函数限制

#### 其他
- 更新Leftdhooks
- 1-3人运动僵尸量减少，5-8人不变（单人在1v1zonemod基础上下调40%小僵尸，双人在2v2基础上降低30%小僵尸，三人在3v3基础上降低25%僵尸量，4人在4v4基础上降低20%僵尸量，5人在正常药役大概增加15-20%，6人在正常药役大概增加30-35%，7人在正常药役大概增加50%，且有双口水，8人在正常药役大概增加65-70%，且有双口水）
witchparty 和 allcharger模式在普通药役的基础上小僵尸再减少17-23%
- 同步上游更新
- 数据库创表文件因为地图记录增加选项需要更改

### 2023年1月1日更新记录
#### infected_control插件
- 增加一个ConVar inf_EnableAutoSpawnTime来控制是否开启自动增加时间
- 自动增加时间效果为，当特感数量低于特感上限/4向下取整+1的数量，或者猴子猎人牛全死或者达到刷特间隔/2时间后，再开启刷特，杀的越快，刷的波数越多，鼓励玩家更有变化的玩，而不是死站桩，站桩依旧有效，但是会面临更多的波数（相当于保底是以前的刷特难度）
- 固定时间效果为： 刷特间隔1.5倍后刷特，16s的话，和原来难度是一样的，24s刷特(原来是小于9s+4s，否则加8s）
- 两种模式可以投票选择，默认自动时间刷特
- 刷特仁慈一点，有tank的时候或者倒地或死亡的人数过半刷特时间不小于设置时间*1.25(16s就是20s）
- 支持暂停功能
- 修复新版本获取下一波特感时间的功能

#### text插件
- 适配新版刷特，提示为固定6特16秒或者自动6特16秒
- 更换模式检测方式

#### ai_boomer_2
- 强喷功能更新，大大降低胖子喷不到人的几率，而且让胖子转动，显得很合理（其实真合理，不过用插件改变不了胖子的喷射路径，只能用这种办法
- 有高度差计算不准确的问题也修了，站高处也能被强制喷了
- 2023/1/8日更新，将胖子喷到第一人后选取喷吐范围内目标按距离升序排序更改为按照胖子视角与当前生还方向角度升序排序
- 2023/1/14日更新，修复四个生还者扎堆无法喷完所有生还者的情况，增加强制被喷前的二次检测
- 2023/1/17日更新，增加每个目标按照角度动态计算喷吐帧数功能

#### ai_jockey_2
- 继续降低高跳角度，降低高跳速度
- 更改冻结之后高跳的速度向量，不要跳太高，而且不要跳过头，推CD加一个限制条件看能否限制猴子落地后快速起跳

#### rpg
- 自动检测有没有数据库，有无数据库都可以运行，修复因为无数据库导致的崩服问题
- 无数据库的缺点，每次进服都需要自己设置出门近战武器

#### l4d_stats
- 更换模式检测方式
- 增加lastannemode列，方便网页显示玩家正在玩的具体模式
- 增加auto列，方便anne23-01版本排行榜写成
- AnneHappy模式关闭tank连跳，无法获得额外加分

#### ai_tank_2
- 恢复检测会不会摔死，但是不消耗情况下不检测是不是会撞墙
- 狡猾tank改为刷特时间的一半或者8s，主要防止时间断情况下消耗能力可能不恢复的问题

#### l4d_hats
- 将排名插件改为可选插件，无排名插件的情况下也能正常运行

#### ai_spitter_2
- 更新ai_spitter_2
- 基于 1.0 版本改造更新，精简代码，优化部分逻辑，增加被控目标优先级功能
- ai_SpitterPinnedPr：6,3,1,5 被控目标的优先级，口水会优先吐优先级高的目标，如果看不到目标则使用默认目标（特感编号，逗号分割）

#### text
- text插件增加生还满人自动关闭高级人机功能
- 增加卸载action拓展功能

#### server
- 增减一个delbot管理员命令，用于多人装逼模式里删除bot的能力
- 对addbot命令增加限制

#### l4d_tongue_block_fix
- 增加smoker可以穿过si拉人，一旦拉成功，可以穿过si和tank的能力

#### l4d_tank_damage_announce
- Tank Damage Announce 2.0, 2023/1/17 日重写，支持显示真正吃铁的情况
- tank_damage_enable：1 是否开启坦克伤害统计
- tank_damage_force_kill_announce：0 坦克被卡死或强制处死是否显示坦克伤害统计
- tank_damage_print_livetime：1 伤害统计是否显示坦克存活时间
- tank_damage_failed_announce：1 生还者团灭时且坦克在场是否显示伤害统计
- tank_damage_print_zero：1 显示坦克伤害统计时是否允许显示对坦克零伤的玩家

注：
	2.0 版本中的铁指具有 m_hasTankGlow 属性且 m_hasTankGlow 属性值为 1，在坦克视野中有光圈显示的物品，如警报车、垃圾桶等
	已兼容多坦克情况

#### SpecListener
- 增加一个插件方便旁观者知道谁在说话

#### show_mic
- 旁观者显示正在讲话的所有人
- 生还者只显示正在说话的旁观者

#### remove
- 如果是救援图，先把包改为药，然后再根据情况处理药和电击器
- 非救援图先处理药，再对包和电击进行修改

#### 其他
- 修改特感增强里检测是否在地面的方式
- 修正一点翻译错误
- 同步上游更新
- 同步率更改为0.024（小僵尸再也看不出有闪现异样），对抗模式保持正常0.014【如果你服务器卡请继续增加同步频率，到你服务器不卡的程度】
- 不加载fixes/l4d2_shove_fix.smx插件

### 2023-03月更新
#### 其他
- 同步zonemod 2.8.1更新
- Anne武器：喷子没改，机枪换弹时间设定同步zonemod
- Anne地图：c7m1 改为固定克，第二节车厢门在第一节车厢门打开之后20秒自动打开

### 2025-10月更新
#### 其他
- 同步上游全部更新
- l4dtoolz更改为fdxx版本
- 增加战役模式和写实模式，其中战役模式占用了写实模式（Anne.vpk更改了写实模式的base模式，从realism改为了coop,所以纯净写实模式实际为纯净战役模式），所以战役模式左上角会显示写实模式，在steam大厅里会显示AnneCoop，写实模式依旧用的写实模式，不过在coop基础上把写实的convar写到了shared_cvar.cfg文件中
- 优化了shared_plugin.cfg里的部分插件增减，增加Coop枪械
- 部分没有源码插件功能合并到server.smx插件里（黑白提醒）,join.smx(屏蔽SM平台提示),l4d_info_editor名称不对，应该为l4d2_melee_spawn_control
- 更新sourcemod到1.12.7195版本
- 还有很多细小更新已经不太记得了，有兴趣可以翻找commit log。

#### 更换地图插件更改
- 不再启用 l4d2_mapchoose.smx（切图）和l4d2_abbw_votemap.smx（换写死的三方）
- 管理员菜单增加adminmenu_mission_list.smx，可以方便更换三方图。 thanks Hoongdou
- 增加l4d2_nativevote.smx,l4d2_source_keyvalues.smx作为更换三方图的前置插件
- l4d2_map_vote.smx为投票下一张三方图插件，map_changer.smx为切换地图插件，两者相辅相成

#### Anne刷特插件infected_control.smx
- 本次刷特插件改动特别大，基本已经抛弃了原Caibiii的找点框架，换成了fdxx的找点框架，并且在fdxx框架里尽可能恢复原Anne插件的功能，然后优化了fdxx的找点框架，大幅降低运行开销，增加了评分系统，分散度系统，高度，距离权重，后面会跟着一篇AI写的详细介绍。

#### 战役刷特 l4d2_dirspawn.smx
- 采用脚本刷特，可以更改特感数量和特感最低刷新时间，支持按照人数增减特感

#### 黑名单插件 l4d2_blacklist.smx
- 普通玩家有3个人的屏蔽名额
- 管理员玩家有10个人的屏蔽名额
- 屏蔽是双向的
- 本次对局内新加的屏蔽人不会直接踢出，只有屏蔽人自己退出对局后再次加入才会设计屏蔽检查

#### rpg插件 rpg.smx
- 增加了很多插件的调度和个性化保存，包括伤害显示、命中反馈、枪械抖动设置

#### 积分插件 l4dstat.smx
- 修改了很多评分细则
- 旁观和娱乐模式不增加在线时长(除了Anne和Anne硬核计入时长)
- 娱乐模式分数平衡
- 硬核模式暂时免疫团灭分

#### ai_tank3.smx 
- 同步树树子上游更新

#### ai_smoker3.smx
- 同步树树子上游更新

### 2026年6月10日-6月11日更新记录
#### 私有玩家武器属性系统
- 新增私有 per-player 枪械/近战属性实验链路，包含 `l4d2_private_license.smx`、`l4d2_pwa_native_attrs.smx`、`l4d2_pma_native_attrs.smx`、`l4d2_pma_trace_attrs.smx`、`l4d2_pma_attackseg_attrs.smx`、`l4d2_player_attr_db.smx`、`l4d2_weaponinfo_dump.smx`。
- `l4d2_private_license.smx` 新增 DB 授权守卫，所有私有武器属性插件启动时会校验 license key、feature、server_id、port 和过期时间；缺少授权时直接加载失败，避免插件文件外流后被普通服务器直接使用。
- 枪械层支持按玩家覆盖伤害、射速、换弹/部署/循环、弹夹、子弹数、散布/后坐/穿透/射程、衰减、Tank 伤害倍率等已验证字段；native 字段通过 detour 极短窗口 apply/restore，避免多人同 tick 串值。
- 近战层拆成基础属性、Trace 轨迹和 Attack Segment 三层：基础属性处理伤害、挥速、idle、伤害类型；Trace 处理范围、方向缩放、yaw 偏移；Attack Segment 处理脚本攻击段里的 start/end dir、命中窗口、duration、动画和 force_dir。
- `l4d2_player_attr_db.smx` 接入 NewAnneWeb 数据库，玩家进服/换配置时读取缓存后的属性表，插件不依赖游戏服之间共享本地文件。
- 管理员枪械手感 preset 改为按当前 vote 武器配置的基线做百分比增强，避免 Anne/coop/其他模式已经改过的武器被原生默认值覆盖；当前 preset 为后坐降低 5%、蹲下准确率增加 5%、衰减降低 3%。
- 管理员原版小刀 preset 改为严格按 `【武器】恢复原版小刀.vpk` 的 `scripts/melee/knife.txt` 写入 `attackseg` 覆盖：主攻击窗口 `0.05-0.35` 并使用 AXE 动画，副攻击 `.7 / 0.08-0.4` 并使用 AXE 副攻击动画；写入前会清理所有模式旧的管理员小刀 PMA/Trace/AttackSeg 覆盖，不再写伤害、挥速或 trace 距离增强。
- `weaponinfo_dump` 用于只读 dump weapon info、melee info、trace/attack segment 默认值，方便后续补齐反编译字段和做实机审计。

#### NewAnneWeb 后台与私有部署
- NewAnneWeb 新增“默认值”和“玩家武器属性”后台入口，可查看枪械默认值、近战默认值、近战轨迹默认值，并按玩家、模式、武器、属性新增/修改/删除覆盖。
- 前台玩家页同步开放武器默认值查看入口；后台额外提供管理员小刀轨迹 preset、管理员枪械手感 preset 和 vote 武器默认值编辑。
- NewAnneWeb 私有 Updater 镜像新增 `private/Anne_Updater_PlayerWeaponAttrs.txt`，用于只给白名单服务器下发玩家武器属性相关插件；私有文件登记到后台文件管理并保持前台隐藏。
- `join.smx` 支持私有更新链接部署，anne2 已验证能通过 `join_autoupdate=2` 下载并 reload 私有插件。
- 因 anne2 的 `addons/sourcemod/gamedata` 目录当前不可写，私有 Updater 清单只下发 `.smx`；gamedata、cfg、sql 支持文件仍保存在 NewAnneWeb 私有镜像中，由人工或后续权限修复后再下发。

### 2026年4月16日-5月16日更新记录
#### 基础环境与上游同步
- SourceMod 更新到 1.12.0.7230，同步 bin、extensions、基础插件和 spcomp 编译器。
- left4dhooks 更新到 1.166，同步 gamedata、include、插件主体和测试/forwards/natives 相关源码。
- 更新 SourceScramble 扩展和 include。
- ZoneMod 更新到 2.9.1a，同步 matchmodes、zonemod/zoneretro/zonehunters/zh/zm 等模式配置。
- 同步 confoglcompmod 更新，修复 `confogl_addcvar` 在 Windows 下的问题，并更新 BossSpawning 逻辑。
- 新增 `scripts/spcomp-docker.sh`，方便 macOS 下通过 Docker 编译 SourcePawn 插件。
- 更新 GitHub Actions 检查与编译流程，包括 `check_plugins.yml` 和 `CompetitiveWithAnne.yml`。

#### 通用修复插件
- `l4d2_fix_changelevel.smx` 切换为 Forgetest 版本，支持部分地图名解析，并替换原 `l4d2_changelevel` 相关 gamedata/include/插件加载项。
- 新增并加载 `l4d2_fix_tank_rock_handoff.smx`，修复 Tank Rocks 在控制权转移时的问题，后续补了一次小修。
- 新增 `l4d2_block_autoaim.smx`，用于 Patch Aim Assist，并加入 `cfg/generalfixes.cfg`。
- `l4d2_hittable_control.smx` 修复 hittable 伤害错误作用到 common 的问题，并增加 breakable hittable fallback。
- `l4d_prop_touching_rules.txt` 更新。
- `l4d2util` 的 SurvivorCharacter enum 重命名，避免和 left4dhooks 冲突；同步影响到 `l4d2_ellis_hunter_bandaid_fix`、`l4d2_getup_slide_fix` 及 archive 里的相关源码。
- `lerpmonitor.smx` 修复通过把 lerp 改到 101 解除硬直的操作，并同步 allcharger、alone、AnneHappy、AnneHappy Hardcore、hunters、witchparty 的相关 shared_settings。
- `1v1.smx` 简化逻辑并修复单人模式问题；同步 `1v1_skeetstats`、`l4d2_skill_detect`、`l4d_boss_percent`、`match_vote` 的翻译和小修复。

#### AnneHappy 与扩展插件
- `l4d_stats.smx` 大幅重构，拆分为多个 include 模块，新增带新奖励、无商店奖励、分数日志、季度排名、回合状态、玩家状态和数据库持久化等模块。
- `l4d_stats.smx` 修复保护队友分数翻倍、部分刷分选项、PPM/KPM 重置和地图记录名单不完整的问题。
- `l4d_stats.smx` 优化季度排名显示，地图记录增加完整玩家名单，数据库结构和 `database.sql` 同步更新。
- 新增 `database_performance_migration.sql`，优化数据库性能，降低统计插件和高峰期插件的数据库压力。
- `rpg.smx` 调整评分逻辑，去除牛牛冲锋和 witchparty 的强势通过分，并修复可能导致刷分的选项。
- `global_chat.smx` 新增全服聊天插件，接入数据库配置，优化全服输出格式，修复全服聊天问题；新增 `!qfmenu` 让玩家控制是否查看全服信息，并增加找队友限制。
- `join.smx` 修复赞助页面和赞助流程，新增 `anne_donate.cfg`，优化 IP 页面显示；fantasydong 组和 Anne 电信服免除广告。
- `l4d2_door_lock.smx` 新增锁门相关功能，增加玩家加载锁安全帽设置，修复强行开始问题，并增加出门前不允许 Bot 活动的限制。
- `network_quality_hint.smx` 新增网络延迟检测插件，方便玩家切换到正确运营商的三线 IP，并优化 `cfg/sourcemod/network_quality_hint.cfg`、`cfg/confogl_rates.cfg` 和 `cfg/server.cfg` 参数。
- `l4d_player_count_unload_mode.smx` 优化高峰期判定，改为统计有效服务器中有玩家服务器占比达到 70% 时触发；新增 `l4d_server_status.is_good_server` 标记，好服务器始终保留给 4 人及以上多人模式，高峰期普通服务器也不开放单人模式，并细化卸载提示。
- `l4d2_hitsound.smx` 新增只对特感生效的开关，并修复命中反馈配置有时整关丢失的问题。
- `l4d2_blacklist.smx` 修复未使用数据库的问题。
- `chatlog.smx`、`l4d2_damage_show.smx`、`veterans.smx`、`server.smx` 修复数据库错误或增加数据库重连处理。
- `server_name.smx` 修复单人模式错误，并减少 `SteamWorks_SetGameDescription` 调用，避免疑似调用过多导致的崩服问题。
- `rygive.smx` 修复可能导致刷分的相关逻辑。

#### 地图、Stripper 与 Nav
- 同步 2026 年 4 月地图更新和后续 stripper review，覆盖 zonemod、zonemod_anne、nextmod、deadman、acemodrv、neomod、apex、eq、pmelite 等多个目录的大量地图 cfg。
- zonemod_anne 同步上游 zonemod 地图改动，包含官图、三方图和多种自定义战役地图的 stripper 更新。
- Carried Off 更新：同步 `cwm1_intro`、`cwm2_warehouse`、`cwm3_drain`、`cwm4_building`，并新增 `cwm1_intro_navfixes.nut`、`cwm2_warehouse_navfixes.nut`。
- Open Road 3 更新：修复 `x1m3_city`，新增 `x1m3_city_navfixes.nut`。
- Detour Ahead 3 更新：修复 `cdta_03warehouse` 导航、fire escape pathing 和 sewer drop tank ban，新增 `cdta_03warehouse_navfixes.nut`，并同步相关 mapinfo。
- 更新 `OutSkirts.cfg`、`versus_3.cfg`、`x1m3_city.cfg`、`cdta_03warehouse.cfg` 等单图修复。
- 同步 `cfg/cfgogl/*/mapinfo.txt` 和多个模式的 shared_plugins/confogl_plugins，保证地图、插件加载和模式配置一致。

#### 配置、广告与文档
- 更新 `README.md` 和相关说明，配合 ZoneMod 版本与默认网页显示调整。
- 更新 `addons/sourcemod/configs/advertisements*.txt`，增加赞助引导语。
- 更新 `addons/sourcemod/configs/databases.cfg`，配合全服聊天、统计、伤害显示等插件的数据库连接与重连。
- 更新 `.gitignore`，减少无关文件进入版本管理。

### 2026年6月3日-6月6日更新记录
#### 刷特插件 infected_control.smx
- 修正重构后刷特节奏过快的问题。新版重构后会在满足开波条件时用 `CreateTimer(0.1)` 异步开下一波，这个 `0.1s` 本身只是避免回调内直接嵌套开波；真正导致体感过快的是普通补波 floor 太低。
- `inf_ai_wave_floor_ratio` 默认值从 `1.35 1.25 1.12 1.00 1.00` 调整为 `1.50 1.40 1.25 1.15 1.10`。以 16 秒刷特间隔为例，简单/普通/困难/专家/极限的普通补波最早时间分别为 `24.0 / 22.4 / 20.0 / 18.4 / 17.6` 秒，用来恢复旧版实战节奏。
- `GetNextSpawnTime()` 不再在没有长定时器时固定返回基础刷新间隔，而是返回当前难度 floor 剩余时间，方便 `text` 或其他插件显示更接近真实的下一波等待时间。
- 删除 anti-baiter Pressure 里可能造成误解的冗余开波分支，明确 Pressure 不会绕过普通补波 floor；`inf_antibait_fast_tp` 只用于不可见存活特感快速传送换点，不等于新增普通补波。
- 修正刷特评分权重说明里的特感顺序，统一按 `S,B,H,P,J,C` 解释距离、高度、流程和分散度权重，避免调参时把 Boomer/Hunter 顺序看错。
- 修复部分翻译颜色显示问题，`infected_control.sp` 引入 `colors`，相关调试、提示和短语颜色按 SourceMod 彩色聊天格式重新整理。
- 新增 `docs/infected_control_spawn_timing_audit_2026-06-03.md`，记录本次刷特节奏问题的原因、修复范围、各难度时序和验证方式。
- 新增 `docs/infected_control_refactor_bug_audit_2026-06-04.md`，按 P1/P2/P3 重新审计重构后的刷特生命周期、队列、传送、低存活阈值、`nb_assault`、anti-baiter debug、flow fallback 等潜在问题。
- 新增 `docs/infected_control_flow_visual_2026-06-04.html`，用可视化页面说明 `StartWave -> OnGameFrame -> MaintainSpawnQueueOnce -> TryNormalSpawnOnce/TryTeleportSpawnOnce -> FindSpawnPosViaNavArea -> DoSpawnAt` 的主流程和 Pressure 分支，方便之后继续查刷特 bug。
- 已重新编译并替换 `addons/sourcemod/plugins/optional/AnneHappy/infected_control.smx`。

#### 特感爬梯加速
- `l4d2_ai_ladder_boost.sp` 升级到 `1.1.0`，把原 `l4d2_si_ladder_booster.smx` 的固定爬梯加速能力合并进新的可视检测爬梯加速插件。
- 新增兼容旧插件的 cvar：`l4d2_ai_ladder_boost` 控制 AI 特感固定爬梯加速，`l4d2_pz_ladder_boost` 控制真人特感固定爬梯加速，`l4d2_boost_multiplier` 控制旧式固定加速倍率。
- 保留新版“未被生还者看见才加速”的逻辑，并继续使用 `l4d2_ladder_boost_enabled`、`l4d2_ladder_boost_multiplier`、`l4d2_ladder_boost_detection`、`l4d2_ladder_boost_cooldown` 等参数控制。
- 新增 `l4d2_ladder_boost_tank`，默认不让通用爬梯加速插件处理 Tank，避免和 `ai_tank3` 的 Tank 爬梯/翻越逻辑互相覆盖。
- 重写运行时 hook 和 timer 管理：AI 通过固定检查 timer 保持稳定，真人特感可继续用 SDKHook 即时检测；开关或倍率变化时会重新刷新 hook，并把已经加速的玩家恢复到正确速度。
- 记录每个玩家当前实际加速倍率，管理员 `sm_ladder_debug`、`sm_ladder_status` 输出会显示 AI/真人、Tank、冷却、当前速度和倍率，排查爬梯异常更直观。
- `allcharger`、`alone`、`annehappy`、`annehappy_hardcore`、`annehappy_shotgun`、`hunters`、`witchparty` 的 `confogl_plugins.cfg` 注释掉旧的 `l4d2_si_ladder_booster.smx`，避免同一功能重复加载。
- 已重新编译并替换 `addons/sourcemod/plugins/optional/AnneHappy/l4d2_ai_ladder_boost.smx`。

#### 全服聊天与多语言翻译
- `global_chat.sp` 的 `!qfmenu` 菜单从写死中文改为完整走 i18n 短语，菜单标题、普通全服接收状态、找队友提示接收状态、管理员锁定提示都改为翻译 key。
- 新增全服聊天菜单短语：`GlobalChat_StatusReceive`、`GlobalChat_StatusBlock`、`GlobalChat_MenuTitle`、`GlobalChat_MenuReceiveNormal`、`GlobalChat_MenuBlockNormal`、`GlobalChat_MenuReceiveLFG`、`GlobalChat_MenuBlockLFG`、`GlobalChat_MenuLFGLocked`。
- 调整全服聊天提示格式，普通全服聊天和找队友提示切换后只显示最终状态，不再把“接收/屏蔽”硬拼进中文句子里，避免其他语言语序不自然。
- 大量整理 `addons/sourcemod/translations` 多语种短语文件，覆盖简中 `chi`、繁中 `zho`、英语、日语、韩语、越南语等目录；补齐部分插件缺失翻译，并修正颜色标签、`#format` 类型、技能提示、禁言/静音菜单、RPG、暂停、Boss 投票、MVP、SourceComms 等常见文本。
- `l4d2_skill_detect` 重点修正空爆、推停、秒牛、舌头自救、死亡冲锋、连跳、警报车等提示的中文语义和参数类型，减少翻译看不懂或参数颜色错位的问题。
- `sourcecomms` 相关翻译统一“禁言/静音/禁言加静音”的表达，避免 gag/mute/silence 混成“堵嘴、沉默”等机器翻译词。
- 同步重新编译受影响插件，包括 `chat-processor.smx`、`global_chat.smx` 以及前面提到的刷特、爬梯插件二进制。

#### 近战与武器配置
- 修复部分模式出门后没有近战的问题。`l4d2_melee_spawn_control.sp` 在当前模式找不到近战配置时会依次 fallback 到 `coop`、`versus`，减少自定义模式名导致第一章近战池读取失败的情况。
- `confoglcompmod` 的 `confogl_addcvar` 处理从单一 64 字符长度拆分为 cvar 名 64 字符、cvar 值 256 字符，避免较长参数值被截断后影响模式配置。
- `AnneHappy.cfg`、`Coop.cfg`、`ShotgunOnly.cfg` 的喷子散布配置恢复中心弹丸，`sgspread_center_pellet` 从 `0` 改为 `1`。
- 已重新编译并替换 `confoglcompmod.smx` 和 `l4d2_melee_spawn_control.smx`。

#### Docker 部署与 A2S 说明
- 新增 `scripts/l4d2-docker.README.md`，说明 Docker 一键部署脚本的适用场景、配置文件、旧脚本迁移、首次安装、日常更新、重启、状态查看、地图上传器、Go Proxy、A2S 防火墙和 Master SNAT。
- 文档补充从旧 `sqproxy` 脚本迁移到 `a2s-proxy-go` 的变量映射，说明旧 `SERVER_IP`、`GAME_PORTS`、`BACKEND_PORTS`、MySQL、RCON、Steam 组等变量如何转为新版 `L4D2_*` 配置。
- 端口模式说明改为 `front-proxy` 和 `a2s-only` 两类：`front-proxy` 兼容旧前置代理行为，`a2s-only` 让 srcds 直接监听公网游戏端口，只把 A2S 查询交给 Go Proxy。
- 明确从旧 `sqproxy` 迁移时默认推荐 `a2s-only`；如果旧配置残留 `L4D2_GO_PROXY_TRANSPARENT_REDIRECT=false`，在默认 `L4D2_GO_PROXY_MODE=a2s-only` 下会自动改回 true。
- 补充 A2S 防火墙默认限速参数：`L4D2_A2S_INFO_RATE/BURST`、`L4D2_A2S_PLAYER_RATE/BURST`、`L4D2_A2S_RULES_RATE/BURST`、`L4D2_A2S_BAN_HITCOUNT`、`L4D2_A2S_BAN_SECONDS`，默认值按单机 8 个求生服放宽，优先保证 Steam 组页面能正常扫到服务器。
- `.gitignore` 同步加入 Docker 部署文档相关忽略项，避免本地部署说明或临时调整误进仓库。

### 2026年6月2日更新记录
#### 插件与源码目录整理
- 按上游 SourceMod 插件目录重新整理 `.smx` 与 `.sp`：运行插件位于 `addons/sourcemod/plugins/`，源码按相同相对路径放在 `addons/sourcemod/scripting/`，方便 release 重新编译后直接覆盖。
- 更新 GitHub Actions 与 `scripts/spcomp-docker.sh` 编译流程，支持按插件路径查找对应源码；SourceMod 官方自带插件源码保留在 `addons/sourcemod/scripting/sourcemod/` 作为例外。
- 补齐一批原二进制插件源码；保留 `AI_HardSI_2_old.smx`、`ai_charger_boomer.smx`、`l4d2_tank_throw.smx` 以及 `infected_control*` 历史版本作为二进制保留项。
- 删除确认不用的 `l4d2_server_update_checker.smx`、`l4d2_mapchanger.smx`、`l4d2_abbw_votemap.smx` 等旧插件，并移除相关模式加载项。

#### AnneHappy 重复插件统一
- 合并 `servercleanup.smx`、`1v1.smx`、`survivor_mvp.smx`、`1v1_skeetstats.smx`、`l4d2_melee_spawn_control.smx` 的 `optional/AnneHappy` 重复副本，统一使用 `plugins/optional/` 根目录版本。
- `survivor_mvp.smx` 合并 AnneHappy 轻量 `[药役MVP统计]` 输出，保留 `sm_mvp` / `sm_kills` 统计功能，并重新编译覆盖根目录插件。
- `alone`、`hunters` 改用 `optional/1v1_skeetstats.smx`，并在模式配置中显式写入 `sm_skeetstat_counttank`、`sm_skeetstat_countwitch`、`sm_skeetstat_brevity`。
- `annehappy`、`coop` 及相关 Anne 系模式改用 `optional/l4d2_melee_spawn_control.smx`，并在 shared_settings 中写入 `l4d2_melee_spawn`、`l4d2_add_melee`，保持原 AnneHappy 默认近战解锁行为。
- 修正迁移后的配置路径：`l4d_tongue_block_fix.smx` 改为从 `fixes/` 加载，`deadman` 中的 `l4d2_lagcomp_manager.smx` 也改为从 `fixes/` 加载。

### 2026年5月26日更新记录
#### 管理菜单与 RPG 回合有效性
- `basecommands.smx` 修复管理员踢人菜单的特感 Bot 显示规则：管理员免疫等级 `<=90` 时不显示感染者 Bot，免疫等级 `>90` 时仍可显示并处理。
- `rygive.smx` 修复 RPG 插件先于 rygive 加载时 `g_bRPG` 没有正确初始化的问题，并修正 RPG library 卸载判断，保证处死特感等功能能正确更新 RPG 回合有效性。
- `rpg.smx` 修复 `L4D_RPG_SetGlobalValue(INDEX_VALID/INDEX_USEBUY, ...)` 只改变量但不返回成功、也不触发 forward 的问题；现在统一走 setter，并在状态变化时通知监听插件。
- 已同步重新编译并替换 `addons/sourcemod/plugins/basecommands.smx`、`addons/sourcemod/plugins/extend/rygive.smx` 和 `addons/sourcemod/plugins/extend/rpg.smx`。

### 2026年5月20日-5月22日更新记录
#### 大厅管理与模式加载
- 新增 `l4d2_lobby_match_manager.smx` 和 `l4d2_vote_returnlobby_patch.smx`，把大厅人数管理和回大厅投票补丁从原有插件逻辑中拆出独立处理。
- 修复大厅只能进入 3 个人的问题，并同步重新编译 `l4d2_lobby_match_manager.smx`。
- `join.smx`、`slots_vote.smx`、`specrates.smx`、`text.smx` 及相关源码配合大厅管理调整，删除部分旧逻辑。
- 多个模式的 `shared_cvars.cfg`、`shared_settings.cfg`、`confogl.cfg`、`server.cfg` 和 `sharedplugins.cfg` 同步更新，保证大厅管理、回大厅补丁和模式加载一致。

#### 数据库与统计插件
- `chatlog.smx`、`global_chat.smx`、`l4d2_blacklist.smx`、`l4d2_damage_show.smx`、`l4d2_hitsound.smx`、`l4d_stats.smx`、`rpg.smx` 等插件回退并清理手动数据库重连逻辑，改为交给 SourceMod 引擎处理连接恢复，避免大量数据库连接失败和换图/切模式崩服。
- `l4d_stats.smx`、`global_chat.smx`、`fornite_l4d.smx`、`l4d_player_count_unload_mode.smx` 降低数据库压力，减少高峰期状态和统计写入相关开销。
- 删除部分插件内对 SQL 结构的自动修改逻辑，数据库主体改为依赖外部 SQL 初始化脚本和配置自行创建，降低插件运行时改表风险。
- `addons/sourcemod/configs/databases.cfg` 和 `.gitignore` 同步整理，删除仓库中的 `.DS_Store` 等无关文件。

#### AnneHappy 动态难度与 Tank 修复
- `ai_tank3.smx` 调整无视野跳相关处理，并修复极限难度回调错误值；`addons/sourcemod/gamedata/l4d2_ai_tank3.txt` 和动态难度配置同步更新。
- 修复单人装逼模式因为动态特感难度导致 Tank 一直连跳的问题，单人模式加载流程和 `docs/annehappy_dynamic_ai_difficulty.md` 同步说明。
- `l4d2_blacklist.smx`、`l4d2_hitsound.smx`、`l4d_stats.smx`、`specrates.smx` 等插件补充小修复并重新编译。

#### 上游同步与地图修复
- 同步上游 `l4d2_fix_tank_rock_handoff` 的 `IsTank` 判断修复，避免未进游戏客户端触发错误判断。
- 同步上游 `l4d2_weapon_attributes` 修复。
- 新增并同步 Parish Overgrowth 的 `PR1_Waterfront_F`、`PR5_Bridge_F` / `pr5_bridge_f` stripper 修复，并修正 `PR5_Bridge_F.cfg`。
- 同步 Dark Carnival Remix 的 `dkr_m2_carnival`、`dkr_m3_tunneloflove` 梯子修复。

#### Rust 刷服器与 GitHub Actions
- 新增 `tools/l4d2_server_browser`，提供 Rust 编写的 L4D2 刷服/查服工具，支持 Steam Master Server、手动分组和 SourceBans 订阅来源。
- 刷服器支持 `A2S_INFO` 查询、分组输出、服务器名/地图/人数/延迟/VAC/标签显示、JSON 输出、名称/地图过滤和配置文件加载。
- 增加原生 GUI，可添加服务器和 SourceBans 订阅、刷新服务器列表、执行 RCON 命令，并读取 CVAR 或公开 rules。
- 新增 `.github/workflows/l4d2_server_browser.yml`，用于构建 Linux、macOS、Windows 多平台产物，并支持通过 `l4d2-browser-v*` tag 创建 GitHub Release。

### 2026年5月19日更新记录
#### l4d_stats 与 global_chat
- `global_chat.smx` 新增 `GlobalChat_Broadcast` native，允许其他插件写入全服广播消息；广播消息不再额外套普通全服聊天前缀。
- `l4d_stats.smx` 地图时间记录适配 AnneHappy 动态难度：自动难度不再作为独立难度比较，而是按本回合自动选定后的固定档位记录和查询最快时间。
- Anne 普通药役、硬核药役、喷子药役在刷新对应地图记录时支持全服通告；通告限定为当前模式、当前地图、当前特感数量、16 秒刷新、不使用商店、当前动态难度档位的最快纪录。
- 地图记录通告格式调整为：`[普通药役/硬核药役/喷子药役地图记录刷新通告]: 玩家名 在 [地图] 刷新 几特16秒无商店难度记录，新纪录为 时间`。
- 修正 AnneHappy Shotgun HardCore 模式的地图记录模式识别顺序，避免喷子药役被提前识别为普通药役或硬核药役。
- `l4dstats_AddClientScore` / `l4dstats_AdddClientScore` native 增加第三个可选 `reason` 参数，可把外部插件加分理由写入 `score_log.reason`。

#### 后续修复
- 修复切换模式、更换地图时部分数据库插件可能崩服的问题。
- 修复部分插件数据库错误日志过多的问题，减少无意义报错。
- 调整动态难度配置和 `docs/annehappy_dynamic_ai_difficulty.md`，补充最新参数说明。

### 2026年5月17日更新记录
#### AnneHappy 动态特感难度
- 新增 `annehappy_dynamic_ai_difficulty.smx`，根据当前生还者队伍的 `l4d_stats` PPM 自动定档，并在生还者离开安全门前完成计算；出门后本回合难度锁定，不再随投票或数据变化即时调整。
- 队伍定档 PPM 使用当前真人生还者的个人 PPM 算术平均，每个玩家权重一致，避免高积分或长时长玩家单独把整队难度拉高。
- 动态难度分为简单、普通、困难、专家、极限 5 档，默认阈值采用当前可用样本分位：P60=`30.89`、P75=`43.23`、P90=`63.70`、P95=`77.57`。
- 当前季度 PPM 因季度时长晚于季度分数上线而失真，默认关闭季度优先；保留 `ah_ai_dynamic_use_quarter_stats`，后续完整季度可改为“季度样本 >= 5 小时使用季度 PPM，否则回退总榜 PPM”。
- 支持从数据库表 `ai_dynamic_ppm_thresholds` 读取每日预计算分位阈值；网页或定时任务可每天凌晨 4 点写入，插件只读取已计算好的结果，读取失败或过期时回退本地 cfg 阈值。
- 新增 `addons/sourcemod/configs/AnneHappy/dynamic_ai_difficulty.cfg`，将各档特感和 Tank 属性拆成独立配置，方便后续不用改源码直接调档位数值。
- 动态难度只调整特感和 Tank 行为属性，不改刷特数量、刷特间隔、刷点距离、传送检测等章节固定节奏。
- 动态难度锁定后会按 `ah_ai_dynamic_enforce_interval` 定期重刷当前档位 cvar，防止旧投票或手动 `sm_cvar` 把普通/简单档覆盖成极限属性。
- 投票菜单移除旧的 `hard_on/hard_off` 和 `crouch_on/crouch_off` 直改 cvar 入口，统一通过 `固定特感难度` 分类管理档位。
- Tank、Boomer、Charger、Spitter、Jockey、Hunter、Smoker 按档位区分关键行为参数；Jockey 抢控保持关闭，由 `target_override` 控制目标。
- 极限档 Hunter 启用 `l4d2_hunter_patch` 的 `convert_leap=1` 和 `crouch_pounce=2`，非极限档固定关闭该强化，避免档位切换后状态残留。
- `ai_hunter_2.smx` 增加对 `l4d2_hunter_patch` 开关变化的监听，动态难度运行时切换极限档时会同步刷新 Hunter 蹲扑兼容参数。
- 极限档 Tank 从最初高压参数略微削弱，降低贴脸停跳压迫、连跳速度上限/冲量；投石距离和翻越/爬梯速率回到专家档，减少卡住或动画状态异常风险。
- 删除旧 AITank3 已无效或不再使用的配置项，例如 `ai_TankSneakTime`、`ai_TankAirAngleRestrict`、`ai_Tank_Bhop`。
- 新增命令 `sm_aippm` 查看当前 PPM、阈值来源和锁定状态；新增 `sm_aidiff 0-5` 支持自动/固定简单/固定普通/固定困难/固定专家/固定极限。

#### 投票菜单与模式加载
- AnneHappy、AnneHappy Hardcore、AnneHappy Shotgun、多人模式、单人模式的投票菜单新增独立分类 `固定特感难度`，可直接投票执行 `sm_aidiff 0-5`；coop 模式不启用该投票项。
- 出门前投票固定难度会立即影响当前回合；出门后投票只记录为下一回合设置，当前回合保持锁定难度不变。
- 动态难度插件已加入 AnneHappy、AnneHappy Hardcore、AnneHappy Shotgun、AllCharger、Alone、Hunters、WitchParty 等相关模式加载流程，避免投票菜单中 `sm_aidiff` 命令不可用。

#### text 插件显示
- `text.smx` 增加动态难度显示，`!xx`、回合开始提示和玩家进服提示会显示 `动态难度[自动-专家]` 或 `动态难度[固定-极限]`。
- 动态难度插件新增当前难度状态 cvar：`ah_ai_dynamic_current_level`、`ah_ai_dynamic_current_mode`、`ah_ai_dynamic_current_ppm`、`ah_ai_dynamic_current_locked`，供 `text.smx` 和后续其他插件读取。

#### l4d_stats 接口
- `l4d_stats` 新增季度游玩时间 native，动态难度可在未来完整季度中使用季度积分 / 季度时长计算玩家 PPM。
- 季度排名数据结构增加 `playtime` 字段，并在季度查询与写入流程中同步维护。

#### 文档与配置
- 新增 `docs/annehappy_dynamic_ai_difficulty.md`，记录 PPM 分档、数据库阈值表结构、动态难度配置说明、投票/命令用法和特感属性差异。
- 新增 `cfg/sourcemod/annehappy_dynamic_ai_difficulty.cfg` 作为默认 cvar 配置，方便服务器直接调整阈值来源、季度统计开关和固定难度模式。

### 2026年6月12日-7月3日更新记录
#### Anne 模式与刷特系统
- 修复 Anne 对抗模式无法使用第三人称的问题，`!tp` 和第三人称相关 cvar 已按 Anne 系模式写入共享配置。
- `infected_control.smx` 持续重构并优化：加入 Left4DHooks PVS/可见性辅助、刷点性能配置、队列和波次决策优化，减少重构版异常刷特、双舌头和过快补波问题。
- 新增 `anne_cvar_shield.smx`，保护 Anne 关键 cvar，避免插件或投票残留把本局难度串到其他模式。
- 新增 26-7 测试配置 `Anne25-11.cfg`，保留旧版 `infected_control25-11.smx` 作为回退，并同步动态难度说明。
- 修复极限难度参数影响其他难度的问题，动态难度切换时会更明确地重置 Tank、Hunter 等档位参数。
- 修复部分情况下安全室近战没有掉落的问题，并整理 `MeleeInTheSafeRoom` 逻辑。
- 刷特投票菜单 `spawn_vote_menu.smx` 回退为 SourceMod 老菜单实现，移除外部菜单依赖；Anne/战役刷特数量、间隔、自动模式、传送检测等设置改为选择一项就发起一次单项投票，预设仍按整套配置投票。
- 新增并整理 not0721 系列 coop/community/mutation 模式、dirspawn preset、武器配置和 SI limit 配置。
- `infected_control` 增加叛徒模式相关逻辑、刷特预设表和多语言短语，便于后续扩展玩法。

#### 玩家体验、投票与反馈
- `hextags_lite.smx` 替换旧 `hextags`，修复称号颜色问题，隐藏管理员命令，配置改为 `hextags_lite.cfg`。
- `global_chat.smx`、`join.smx` 和相关翻译补齐更多多语言提示，加入全服聊天状态、找队友接收状态等短语。
- `l4d_stats.smx` 修复季度排名和持久化细节，补充回合状态记录，降低部分数据库和高峰期状态写入问题。
- `l4d_stats.smx` 调整三方图积分结算：普通三方图实际计时超过 5 分钟才发放安全屋过关分和强势通过分，官方地图维持原有积分；三方救援关不发团队过关分，但地图计时、地图记录和特感统计照常保存。
- `l4d2_hitsound.smx` 合并原 `killsound`/叮叮叮音效投票能力，删除 `sound_on/off` 旧投票文件，把命中、击杀、爆头音效与图标统一到反馈插件管理。
- `spechud.sp` 更新旁观 HUD：显示 ping，调整奖励百分比拆分，并修复旁观延迟显示问题。
- 禁用 `basevotes.smx`，删除无蓄力 Hunter 直投入口，减少和 Anne 动态难度/投票菜单冲突。
- `server_name.smx` 不再直接改写 SourceBans description，相关展示交给外部 proxy 程序处理。
- 高峰期卸载与 NPC 管理降低检测/提示频率，减少高峰期额外开销。
- 隐藏部分管理员命令输出，减少普通玩家聊天区干扰。

#### 上游同步、地图与核心依赖
- 更新 Left4DHooks、gamedata、include 与测试源码，补齐新 native/forward，并同步重新编译相关插件。
- 更新 `ai_tank3.smx`，修复 RPG 分数权限错误和极限难度回调/参数问题，调整 Tank 行为配置。
- 同步上游地图和 stripper 修复：Dead Center 2025、City 17、No Echo m3、Carried Off `cwm1_intro` 等，并把适用的 zonemod 更新同步到 `zonemod_anne`。
- 同步 `cwm1_intro` hittable/clipwall 等修复，补齐多个模式的 `mapinfo.txt`。
- 删除仓库内 Rust 刷服器工具和 Docker 部署 README，相关能力迁移到外部工具/网页链路维护。
- 更新 `basevotes.smx` 位置、SourceMod 配置、数据库表字段和若干文档，保持插件包结构更清晰。

### 2026年7月14日动态难度热修复
- 修复动态难度硬编码 `level0` 把 AnneHappy 参数覆盖到 1vHunters、Alone、WitchParty 等模式的问题；插件改为在各模式配置执行完成后记录实际 CVar 基线，并在切档、换图和卸载时恢复。
- 删除错误补入简单至专家档的 `z_lunge_up 0`、`z_lunge_interval 0.08`、`z_lunge_cooldown 0` 等伪基线，修复旧 `ai_hunter_2` 下 Hunter 原地飞、反复磕头的问题，同时避免 Jockey、Tank、Boomer 参数被错误重置。
- 极限与音理档仍保留各自明确配置；退出高难档时由运行时基线恢复当前模式原值，避免高难参数残留。

### 2026年7月15日动态难度修复
- 修复受控 CVar 基线扫描可能遗漏后续难度章节的问题；现在明确扫描 `level1` 至 `level6`，切回专家及以下时不会残留极限或音理独有参数。
- 修复旧 `ai_boomer_2` 在动态档位启用上抬/转向后仍可能保留向下俯角，导致 Boomer 朝地面喷吐的问题；首次瞄准和多目标转向现在都至少保留 5 度仰角，不改变连跳与跳喷参数。
- 清理动态难度配置中当前 AI 插件未注册的 4 个旧 CVar；保留可由 SourceMod 查找和修改的 3 个隐藏/launcher CVar。
- 修复从固定难度切回自动时，在 PPM 数据暂不可用的情况下仍保留音理/高难 CVar 的问题；现在会先应用简单档作为安全基线，统计可用后再自动定档。
- 修复服务器控制台/RCON 执行 `sm_aidiff` 仍被出门锁定逻辑延迟到下一回合、导致运维切档看似未生效的问题；控制台/RCON 现在立即应用，玩家出门后执行管理员命令仍从下一回合生效。
- 为 Boomer2 新增默认关闭的 `ai_BoomerJumpVomit`，为 Smoker3 新增默认关闭的空中吐舌开关；两者仅在音理档开启，原连跳逻辑照常执行，不额外强制起跳，只允许已经处于空中的 AI 使用能力，不延迟地面攻击或改变原触发距离。

### 2026年7月16日新玩家下载优化
- 重构 `l4d2_blackscreen_fix.smx` 的 FastDL 调度：新玩家首次连接时优先下载命中反馈图标和非内置反馈音效，跳舞资源改为过关换图时补齐。
- `restrict_strings.cfg` 现在是首进优先下载清单，共包含 44 个反馈材质文件和 17 个去重后的反馈音效文件；跳舞模型不再首进下载。
- 新增 `deferred_strings.cfg`，将 60 首跳舞歌曲默认分成 8 组；每次实际 `changelevel` 随机加入一组，同一轮 8 组全部出现前不会重复，轮完后重新洗牌。可通过 `sm_fixscreen_deferred_group_count` 调整分组数量，客户端已有文件会由游戏缓存自动跳过。
- 3 个相互依赖的跳舞模型文件会在玩家第一次过关换图时一起下载，避免只下载部分模型后出现错误模型；同次换图还会下载一组随机歌曲，之后按随机无重复顺序继续补齐。
- 当前 124 个反馈、模型和舞曲资源已按原目录生成 `.bz2` 并迁入 NewAnneWeb 文件管理，FastDL 切换到 `http://anne.trygek.com/fastdl/left4dead2`，由 Cloudflare 缓存加速。

### 2026年7月22日动态难度 PPM 修复
- 修复自动难度在 `round_start` 过早锁定队伍 PPM，导致随后切到旁观的玩家仍留在本回合定档快照中的问题。
- 回合开始时的自动档位现在仅作临时结果；安全区内生还者名单变化会使临时 PPM 失效，第一名生还者出门时再按当时仍在生还者队伍的真人重新计算并锁档。旁观者和 Bot 均不参与队伍 PPM。

### 2026年7月23日 FastDL 过图稳定性修复
- 移除 `l4d2_blackscreen_fix.smx` 对引擎私有 `CNetworkStringTable::DeleteAllStrings()` 的调用，避免在过图加载期间清空 `downloadables` 字符串表导致服务器崩溃或被守护程序重启。
- 下载调度改为纯追加：每张图只加入反馈优先资源，实际过关时通过 SourceMod 官方 `AddFileToDownloadsTable()` 追加 3 个跳舞模型和一组随机舞曲，不再删除、覆盖或恢复任何字符串表项目。
- `fornite_l4d.smx` 保留原有的全部跳舞资源下载登记，并新增默认关闭的 `sm_emotes_add_downloads` 开关；当前服务器由全局加载的 `l4d2_blackscreen_fix.smx` 管理分组下载，其他服务器可开启该开关恢复一次性下载。

### 2026年7月26日地图记录 v2
- `l4d_stats.smx` 新增通用 `ruleset_key`、规则版本、记录策略和计时/难度档案；Anne 系模式保持最佳成绩榜，合作/生存等模式也可独立记录，对抗、写实对抗和清道夫改为不比最快的回合历史。
- 新增 `map_runs`、`map_run_players`、`legacy_map_bests` 表和可重复执行的迁移/回滚脚本；旧 `timedmaps`/`timedmap_runs` 保留，并区分“旧玩家最佳”与“真实局”。
- NewAnneWeb 已按玩法、版本、难度/档位、队伍人数和 Anne 刷特参数读取 v2 记录，个人页、地图列表和详情页已同步；部署步骤见 `docs/map_records_v2_migration.md`。

### 2026年8月10日 Boomer/Spitter Path Follow 连跳
- `anne_nextbot` 原生扩展升级到 1.3.0，继续作为唯一的 `PathFollower::Update` detour，并在原生层直接复制有界路径节点值；Tank、Charger、Boomer、Spitter 统一通过 native 读取快照，SourcePawn 不再接收或读取 PathFollower/PathSegment 指针。公共路径签名与虚表偏移也统一收口到 `anne_nextbot.games.txt`。
- Tank `ai_tank3` 升级到 1.0.0.4，Charger `ai_charger3` 升级到 1.0.1.4，既有路径连跳已接入同一 native 快照；各自 gamedata 只保留爪击、冲撞和 locomotion 等专用调用，不再重复维护公共 PathFollower 定义。
- Boomer 升级为 `ai_boomer_3.smx` 3.0.4，Spitter 升级为 `ai_spitter_3.smx` 3.0.2；连跳会优先沿有效路径前视点前进，路径过期、被遮挡或前方存在攀爬/跳缝等特殊移动时自动保留原生 AI/直线行为。
- 四个 AI 统一使用 `ai_path_movement.inc` 的滞空时间预测、墙体/落点/局部断层安全检查和渐进式空中速度修正；Charger 的冲锋、重寻路和侧向博弈仍由其状态机负责。
- Boomer 在拐角等暂时失去直视的场景仍可依靠有效 PathFollower 路径继续接近，同时保留 26-07 AI2 的喷吐仰角修复。
- 当前 2026-08 AnneHappy、Hardcore 和 Shotgun 配置加载 AI3；`Anne26-07.cfg` 继续加载未修改的 `ai_boomer_2.smx` 与 `ai_spitter_2.smx`，作为 26-07 回滚版本。

### 2026年8月13日 infected_control 审计修复
- `infected_control.smx` 升级到 2026-08-13.2，修复一轮全量代码审计发现的计数与状态问题；波次时序契约（击杀阶段、独立 16 秒基础倒计时、Anti-Bait 无上限保持）行为不变。
- 修复特感存活计数双重统计：`RecalcSiCapFromAlive` 等全图清点现在跳过踢出队列中的临时实体，避免传送踢出期间职业/总量上限被提前打满。
- 修复动态 Nav 拓扑（电梯等）重建后进度导出失败会让找位永远停在 Pending 的死锁；现在清除等待标记并回退旧版 Flow 分桶，导演兜底恢复可用。
- 修复跨图缓存污染：生还者进度回退值与分桶存活特感计数缓存在回合/换图时复位，不再因新图 `GetGameTime` 回落而沿用上一张图的数据；构建分桶时泄漏的两个列表句柄已释放。
- Nav 分桶磁盘缓存更健壮：元数据匹配但没有任何有效区域的残缺缓存会被删除并触发重建；导出失败时清理半截文件，避免下次误加载。
- 修复传送监督两处问题：出生时间未知不再被当作永久出生宽限（看门狗硬恢复后的存活特感现在可以被正常传送，收编时会补盖出生时间戳）；Smoker 技能未就绪期间照常累计隐身计时，就绪后即可传送，无需重新攒满秒数。
- `GetNextSpawnTime` native 在击杀阶段返回“剩余检查窗口 + 完整基础倒计时”的上界估算，暂停时无记录也按冻结时钟继续估算，不再把击杀阶段耗时折算进基础倒计时。
- Anti-Bait 状态机重设计：散开解除保持改为需要持续确认——新增 `inf_antibait_spread_confirm`（默认 3 秒），队形必须连续散开这么久才会从 Pressure 降级；“稍微走一步马上回来”的假走位不再能骗掉强化保持，散开也不再重置停滞时钟。武装窗口内重新集结且仍停滞的队伍会直接重返 Pressure，视作同一次保持的延续。
- Anti-Bait 进度快照解耦：生还者 flow 读取失败（电梯、坏 Nav）不再被算作“脆弱成员”而错误阻止/解除保持，位置照常参与队形统计，仅进度统计跳过；flow 恢复可读时补建基线，同样不重置停滞时钟。
- 内鬼实体化不再受 `totalSI` 上限限制：处于放行状态且已到释放波的内鬼（名额已在开波时从该波 AI 预算中扣除），即使残存 AI 暂时占满上限也可实体化，AI 补位在超编期间自动暂停。
- `create_panic_event` 改为 60 秒滚动窗口：每收到新的 panic 事件即刷新，`panic_event_finished` 立即清除；防止三方图只发开始事件不发结束事件导致 Anti-Bait 整回合被静默旁路，连续/无限尸潮脚本会持续刷新窗口不受影响。
- `sm_wavestatus` 与 Nav 调试命令回执改用翻译短语（新增中/繁/英/日/韩/越 12 条短语），不再硬编码中文。
- 提前触发倒计时的“生还者健康 + 无 Tank”仁慈门控确认为有意设计，已写入 AGENTS.md 行为契约（连同散开确认与内鬼豁免语义）。

### 2026年8月13日 AI3 特感插件审核修复
- `ai_tank3` 升级到 1.0.0.8：`OnPlayerRunCmd` 现在聚合各子逻辑的返回值再返回，修复扔石头距离限制、反头顶卡强制投石与连跳跳跃按键修改被引擎丢弃的问题；挥拳锁视角改为统一使用 GameTime 时钟；投石出手高度改为按动画活动名解析而非依赖序列号与枚举数值巧合；`tank_swing_range` 变更钩子不再随换图重复挂载。
- `ai_charger3` 升级到 1.0.1.6：修复状态机 `transitionTo` 中旧状态 `OnExit` 因先判断后读取而永远不会执行的问题，空中急停、后跳与人为冲锋延时标记现在会在状态切换时正确重置；`player_spawn` 事件改为 Post 钩子；梯子上清除跳/蹲输入后正确返回 `Plugin_Changed`。
- `ai_boomer_3` 升级到 3.0.6：`L4D_OnVomitedUpon` 增加 attacker 有效性校验，修复胆汁弹等 attacker 为 0 的场景每次触发报错的问题；已存在转喷队列时不再重复构建，避免强喷递归导致目标重复膨胀；修复目标选择提前返回时的 trace 句柄泄漏与强制被喷循环中标错玩家的问题；最近生还者查询增加 0.2 秒缓存以降低每帧排序开销。
- `ai_spitter_3` 升级到 3.0.4：修复“人多处”目标策略误用被控目标坐标（含 -1 索引报错）的复制粘贴错误；修复 `getTargetByPriority` 在有人被控或仅剩单人时的 ArrayList 句柄泄漏；场上仅剩 1 名生还者时也能正确按路程选为目标；人群目标累加距离前显式清零，移除条件恒假的射线过滤器死代码。
- 射线开销优化：`ai_path_movement.inc` 新增起跳安全检查失败节流——因撞墙/断层/落点危险导致的检查失败在 0.1 秒冷却内不再重试，四个 AI 的地面起跳尝试统一接入，特感被地形卡住时的 hull/ray trace 开销降为原来的约 1/6（60 tick 下），多牛阵容收益最明显；`AIPathMovement_IsJumpRouteSafe` 将零射线的无视野角度拒绝提前到 hull trace 之前，被拒绝的尝试不再产生任何 trace。

### 2026年8月13日 命中反馈音效套装定制化
- `l4d2_hitsound.smx` 音效套装新增两个可选配置键，用于自定义“何时响”：`headshot_kill` 为爆头击杀指定专用音效（留空则沿用 headshot 音，即旧行为）；`stack` 控制该套装是否每个命中/击杀事件立即独立播放（可同帧叠加）。`stack` 缺省为 1（叠加），显式写 `stack 0` 才启用“同帧只播一条、击杀>爆头>命中”的优先级合并。
- 套装 9“原叮投票插件”借此复刻老 killsound(Dingshot) 的触发手感：爆头命中=叮（littlereward）、爆头击杀=钟声（bell_normal）、非爆头命中/击杀不响；霰弹一枪多杀恢复逐次叮声叠加。
- `!snd` 主菜单向所有玩家开放两项个人播放设置（仅存本服 KV，不入数据库）：“爆头击杀专用音 开/关”（关闭时爆头击杀回退普通爆头音）与“音效播放模式”三态切换（跟随套装/强制叠加/强制合并），切换回执使用翻译短语（新增中/繁/英/日/韩/越 5 条短语）说明各模式含义。
### 2026年8月13日 网络质量上报
- `network_quality_hint.smx` 升级到 1.1.4。插件源码仍默认 `nqh_report_enable "0"`，本地 ping/loss/choke 检测不依赖上报；本仓库在 `cfg/sourcemod/network_quality_hint.cfg` 为网站白名单内的 Anne 游戏服显式打开上报。
- 上报需要 SteamWorks。未安装 SteamWorks 时插件仍可加载并做本地提示，但不会向 `nqh_report_url` 发送数据。
- 未进网站白名单的社区服请保持或改回 `nqh_report_enable "0"`。
### 2026年8月13日 帽子/皮肤保存修复
- `l4d_hats.smx` 升级到 1.46.1：新增 `Hats_SetClientHat` / `Hats_GetClientHat` native，RPG 回戴不再走 `sm_hatclient` 控制台命令。
- 关闭帽子时 `L4D_OnHatLoadSave` 改为回传 `-1`，不再和第一顶帽子的 0 号索引冲突；Cookie 删除与自动回戴改为跟随帽子菜单权限（含前 100），并等待积分缓存就绪，避免把已保存帽子清掉。
- `rpg.smx` 升级到 2.0.1：数据库加载完成后再回戴帽子、皮肤和轮廓；积分排行榜尚未就绪时不再把帽子/皮肤清成 0。
- 第一顶帽子用 `-2` 存库，避免 `HAT=0` 既表示“没帽子”又表示“第一顶”；进服先选帽子再读到旧数据时，不会把刚选的帽子覆盖掉。
- 皮肤存在同样的“数据库异步加载后不回戴、排行榜未就绪就清除”问题，已一并修复；称号、后坐力、伤害 HUD、命中音效等走各自加载完成回调或独立 Cookie/数据库，没有同样的回戴空洞。

### 2026年8月13日 全员新人组队加成
- `l4d_stats.smx` 升级到 1.5.6：当场上真人幸存者都是新人且人数达到 4 人时，全员获得 1.5 倍新人组队加成，不再因为“新人本身不吃带新倍率”而谁都拿不到。
- 1～3 名新人时仍维持原规则：只有非新人幸存者按 1.1 / 1.3 / 1.5 吃带新倍率。
- 新增 `l4d_stats_newbie_bonus_all_newbie_multiplier`（默认 1.5）和 `l4d_stats_newbie_bonus_all_newbie_min`（默认 4）；出门、过关和救援关提示按语言说明这是全员组队加成。
### 2026年8月13日 text 插件状态提示翻译
- `optional/AnneHappy/text.smx` 的 `!xx` / 进服 / 回合开始状态行改为按客户端语言输出，不再向英语玩家打印“特感、连跳、动态难度、回血”等硬编码中文。
- 英语不再使用“does not exceed 10 special”这类直译；日语不再把 AnneHappy 误译成“アンハッピー”。
### 2026年8月13日 Survivor MVP 翻译
- `survivor_mvp.smx` 升级到 0.3.4：回合 MVP/LVP、个人排名和机器人前缀不再写死中文，改为按客户端语言输出；英语玩家不会再看到“特感/小僵尸/友伤/[机器人]”。
- 日/韩/越去掉把“特感、黑枪、药役”机翻成“特殊感觉、黑色枪、药品”的错误；西班牙语补上原先缺失的 Tag 与药役统计条目。
### 2026年8月13日 l4d_stats 聊天栏 i18n
- `l4d_stats.smx` 升级到 1.5.6：聊天栏剩余硬编码英文改为翻译短语，简中/繁中/英/日/韩/越 315 条短语已对齐；语言子目录不再只有地图记录那 13 条。
- 特感击杀、舌头/猎人救援、秒牛救人、Tank 石击等公告按玩家语言显示职业名（如简中舌头/胖子/猎人/口水/猴子/牛/坦克/女巫），真人玩家仍显示其昵称。
- 地图记录队伍回退名、控制台 `[RANK]` 前缀一并走 i18n；`global_chat.smx` 升级到 1.1.1，全服地图记录广播使用同一套队伍名翻译。
### 2026年8月13日 Anne Tank 刷新提示翻译
- `optional/AnneHappy/l4d2_tank_announce.smx` 升级到 1.0.1.1：聊天、Hint、中央文字全部走 i18n；玩家/AI 前缀按客户端语言生成，英语玩家不再看到硬编码的“(玩家)”。
- 英语不再使用中文直译（“has been generated / controller”），并补齐 Hint 短语；西语补上原先缺失的 Anne 专用条目。
- 顺带统一对抗版 `Spawned` 短语的日/韩/越/繁中用词，Tank 专有名词保留。
### 2026年8月13日 水中减速提示翻译
- 修正 `l4d2_slowdown_control` 的 Tank 在场/离场水中减速聊天提示：英语不再使用中文直译（如 “tank generation”），越南语不再把 Tank 误译成“xe tăng”，日语两条提示的插件名也不再前后不一致。
- 简中、繁中、英、日、韩、越六种语言统一为上游原意：Tank 在场时水中减速减弱，Tank 离场后恢复正常。

### 2026年8月13日 server_name AI 难度标签残留
- `server_name.smx` 升级到 1.4.8：`[AI:专家]` 这类房间名标签只在 `annehappy_dynamic_ai_difficulty.smx` 实际加载且已定档时显示。
- 动态难度插件卸载后，SourceMod 会留下 `ah_ai_dynamic_current_level`；旧逻辑只要看到残留 1-6 档就会继续写进 `hostname` / `sn_main_name`。现在改为检测插件是否在跑，并清掉已经写进房间名的 `[AI:...]`。
- `annehappy_dynamic_ai_difficulty.smx` 升级到 2026.08.13.1：注册 `annehappy_dynamic_ai_difficulty` 库，卸载时把 `current_level` / `current_mode` / `current_ppm` / `current_locked` 清回 0，避免 HUD、`!xx` 和刷特策略继续读到旧档位。

### 2026年8月13日 Scripted HUD 自定义槽位与白框修复
- `extend/l4d2_scripted_hud.smx` 升级到 1.2.0：HUD 3 / HUD 4 支持玩家自选显示内容，`!hudmenu` 新增“HUD 3/4 显示内容”子菜单，可在“跟随服务器默认 / 生还者状态 / 特感血量 / 击杀统计 / 玩家延迟”之间切换；选择写入 Cookie 与 `scripted_hud_prefs` 数据库（旧表自动 ALTER 迁移新列），跨服保留。
- 特感血量页显示存活特感数/上限、每只小特（舌/胖/猎/口/猴/牛）的当前血量、Tank 当前/最大血量与女巫数量；击杀统计页按生还者统计本回合特感/普感击杀；延迟页列出真人玩家 ping（生还者优先）。全部文字走翻译短语（简中/繁中/英/日/韩/越）。
- 加固“打开 hudmenu 时偶发三个白色描边空矩形”的问题：这类空框是 EMS 脚本 HUD 槽位在“可见但缺 NOBG/TEXT 标志”瞬态下画出的空背景面板。per-client flags 现在按服务器权威 flags 重建，ResetHUD 刷新窗口不再可能把 flags 清成 0 下发；地图开始时显式隐藏两个 HUD 插件都不用的 EMS 槽位 4–7，杜绝遗留槽位数据画空框。
- HUD 面板高度按每位玩家实际文本行数个性化（新增 m_fScriptedHUDHeight sendproxy），多行自定义内容不再被裁切；`l4d2_scripted_hud_hud3_team` 默认从 2（仅感染者可见）改为 0（全体），生还者自选的 HUD 3 内容现在真正可见。
- HUD 2 新增"团灭次数"字段：读取 `server.smx` 发布的 `anne_round_wipe_count`（当前地图团灭数，切图/通关清零），团灭 ≥1 次时在 HUD 2 末尾显示 `[团灭xN]`，只进 HUD 不写入房间名；可在 `!hudmenu` → "HUD 2 显示字段" 单独开关。已保存过 HUD 2 偏好的老玩家该字段默认关闭，需在菜单中手动开启一次；新玩家默认开启。

### 2026年8月13日 Scripted HUD 扩展内容源
- `extend/l4d2_scripted_hud.smx` 升级到 1.3.0：HUD 3 / HUD 4 内容菜单新增六项，均可按槽位自选并写入 Cookie/数据库。
- 坦克伤害榜：按本场对坦克伤害排序（最多 4 人，带百分比）；坦克死后保留榜单直到下一场坦克，无坦克时显示“当前无坦克”。
- 队伍道具：每位生还者一行压缩显示投掷物/医疗/临时补给（火/管/胆、包/电/燃/爆、药/针，空为 -）。
- 下一波特感：读取 `infected_control` 的 `GetNextSpawnTime` native（插件未加载时显示 --），并附场上小特数/上限。
- 速度/连跳：显示自己（旁观则跟随观察目标）的水平速度与本次连跳峰值；落地走稳约 0.25 秒后清峰值。
- 回合计时+尸潮：从 `round_start` 起算 mm:ss；`create_panic_event` 的 60 秒滚动窗口内显示“进行中”，否则显示导演尸潮倒计时（`L4D2CT_MobSpawnTimer`）。
- 女巫距离预警：最近一只女巫的米制距离与状态（静/近/警觉/激怒），15 米内标“近”；多只时另计剩余数量。全部新增短语走六语翻译。

### 2026年8月13日 Scripted HUD 15 槽全开
- `extend/l4d2_scripted_hud.smx` 升级到 1.4.0：L4D2 EMS 的 15 个引擎槽位全部可由玩家在 `!hudmenu` →「全部 15 个 HUD 槽位」里指定显示内容（服务器默认 / 未使用 / 生还者状态 / 特感血量 / 击杀统计 / 延迟 / 坦克伤害榜 / 队伍道具 / 下一波 / 速度 / 回合计时 / 女巫预警 / 进度坦克女巫 / 服务器状态）。
- HUD 1–4 默认行为不变；槽位 5–8（引擎 4–7）默认隐藏，选内容后出现在左侧栏。槽位 9–15（引擎 8–14）默认透传引擎击杀列表；只有自己把内容绑到该槽时才会覆盖对应击杀行，并移到右侧下方以免挡住准星。
- 偏好写入 Cookie 与 `scripted_hud_prefs`（`hud_mask` 扩为 smallint，新增 `slot_sources`；旧 6 段 Cookie 和 hud3/hud4 列仍可读取）。六语菜单/槽位名已补全。
- 1.4.1：槽位坐标按屏幕比例排版。`!hudmenu` →「屏幕布局」可选 16:9 / 16:10 / 4:3 / 21:9。额外槽左侧 4–9、右侧 10–14 分行间距加大，避开 HUD1–4、击杀列表、准星和武器栏；4:3 收窄防右裁切，21:9 收到中间 16:9 安全区。每人通过 SendProxy 用自己的布局，不互相覆盖。
- 1.4.2：特感血量、下一波倒计时、下一波刷新队列，以及 HUD2 的「特感数量/间隔」只给旁观和特感看，生还者整槽隐藏；菜单用「（旁观/特感）」标注。新增「下一波刷新队列」内容源，读取 `infected_control` 的 `InfectedControl_GetSpawnQueue`（旧插件显示 --）。同列额外槽按实际行数向下堆叠，额外槽最多 4 行、HUD3/4 最多 6 行，避免长文本互相重叠。
### 2026年8月13日 刷特分散度与职业多样性
- `infected_control.smx` 升级到 2026-08-13.11：再压一档 Hunter / Jockey / Charger 后方生成。硬拒绝 **-5→-4**（`inf_score_behind_reject_gap_hjc`），落后扣分倍率 **2.0→2.5**；Flow 后锚收到 **-4/-3**。Hunter rear 0.15→0.05，Jockey 不再吃 rear。同进度点仍可评分。Smoker / Spitter / Boomer 与波次时序不变。
- `infected_control.smx` 升级到 2026-08-13.10：继续压低 Hunter / Jockey / Charger 刷在生还者后方的几率。这三类后方硬拒绝从全局 -8 收到 **-5**（`inf_score_behind_reject_gap_hjc`），落后扣分按 `inf_score_behind_hjc_scale`（默认 **2.0**）加倍；Flow 曲线后锚从 -10/-9 收到 **-5/-4**，同进度点仍可评分。Hunter 战术质量减少 rear、改偏侧翼/边缘；Jockey rear 权重 0.15→0.05。Smoker / Spitter / Boomer 的全局后方规则不变。波次时序契约不变。
- `infected_control.smx` 升级到 2026-08-13.9：硬分散再降一档。`inf_spawn_sep_radius` 150→**120**，`inf_spawn_sep_ttl` 2.5→**1.5**；同 Nav 冷却 `NAV_CD_SECS` 保持 **1.0** 秒。波次时序契约不变。
- `infected_control.smx` 升级到 2026-08-13.8：Hunter 准备突袭距离略往外放。首选档 350–750 改为 **350–850**，距离甜点从环的 38%（约 500）改到 48%（约 **590**），仍落在中距带，不回到原来的 950 远点。牛 / Jockey 档位不变。波次时序契约不变。
- `infected_control.smx` 升级到 2026-08-13.7：收一点分散度，避免牛 / Jockey / Hunter 经常落到过远的点。Hunter 首选档 350–950 收成 **350–750**，距离甜点从环的 45% 改到 38%（约 500），高点距离折减 0.90→0.95、高点补偿上限 800→450，减少“远处高台折算成中距”的远点。Jockey 首选档 250–700 收成 **250–550**，牛 **250–600**，甜点略前移；两者分散度权重 1.15/1.00→0.75/0.65。全局硬分散半径 180→150、核惩罚 40→30；评分名额近/中/远 6/4/2 改为 **6/5/1**。波次时序契约不变。
- `infected_control.smx` 升级到 2026-08-13.6：距离档位从 10 档收回 **6 档**（stage 0 仍是完整首选区间，其后 5 档在首选上界与最远上界之间线性扩圈）。10 档时单环只有一两百单位，再切近/中/远没有区分度；6 档让每一环宽到三分位有明确距离含义。近/中/远改为按**当前档搜索环**（本档 `scanMin..maxRange`）三等分，不再用当前页 min/max，避免第一页只覆盖环的近端时把“近”再切成近中远。扇区配额仍是前 2/3 档受限（0..3）、后 1/3 放开（4..5）。波次时序契约不变。
- `infected_control.smx` 升级到 2026-08-13.5：评分名额由“每 tick 先到先得的 8 个合格点”改为当前候选页按路径距离三分位分配 **近 6 / 中 4 / 远 2**（合计 12）。页内按 3:2:1 交错消费，三分位满额后跳过昂贵可见/路径检查；某一档没有剩余候选时名额溢出到其它档，避免空档拖慢出特。`inf_spawn_nav_expensive_per_slice` 默认 16→24，给满额 12 个评分点留出精判次数。CVar：`inf_spawn_budget_near/mid/far`（全 0 关闭三分位，退回整页名额+洗牌）。ranked 高点通道组内仍保序，只做三分位交错。波次时序契约不变。
- 距离档位由 6 档细分为 10 档：各职业首选档（stage 0，如 Smoker 500–1200）保持不切分，避免刷点整体更贴脸；失败后的扩圈在首选上界与最远上界之间线性插值（Smoker 每档 +200 至 3000），每次升档只多扫一小环，距离升级更平滑，单环候选也更容易被一页洗牌完整覆盖。扇区配额相应改为“前 2/3 档受限、后 1/3 放开”。
- 有向候选分页读取后页内洗牌（`inf_spawn_candidate_shuffle`，默认开）：原实现按路径距离升序消费候选、每次尝试最多接受 8 个合格点，等于永远只在“最近的一小簇”里选优；洗牌后进入评分的候选覆盖整个距离带。ranked 高点通道不洗牌，保留其排序收益。
- 硬分散参数 CVar 化并加强：`inf_spawn_sep_radius`（默认 180，原硬编码 80）与 `inf_spawn_sep_ttl`（默认 2.5 秒，原 0.5 秒），仍随特感上限缩放。
- 分散度评分新增连续核密度惩罚：对存活特感与最近刷点按 exp(-d/r) 累加扣分（`inf_spawn_kernel_radius` 默认 280、`inf_spawn_kernel_points` 默认 40），弥补“只记最近 3 次扇区”的粗粒度记忆；扇区惩罚保留。
- 新增波内扇区配额：单波单扇区落点数 ≤ ceil(特感上限/扇区数)+`inf_spawn_sector_quota_bonus`（默认 +1，设 -1 关闭）；只约束前四个距离带，远带与导演兜底不受限，狭长地形不会因配额刷不出特感。
- 高点优先改走扩展 ranked 有向候选：重新启用 `inf_nav_high_sort_scale`（新默认 Smoker 0.85 / Hunter 0.90），高于目标 `inf_nav_high_sort_min_height`（默认 64）以上的候选按折减距离前置进入有限的评分名额，高位点不再只能靠评分在近地面簇里“事后加分”。
- 职业多样性：选类稀缺度加入 ±`inf_class_scarcity_jitter`（默认 0.06）的小幅随机抖动，打散占用率接近的职业之间的固定轮转；支援闸门（Boomer/Spitter 需先刷压制类）每波按 `inf_support_gate_waive_prob`（默认 0.15）随机放宽一波，Breach 波不参与放宽。
- `[SCORE-CHOSEN]` 调试日志与 `sm_navdebug` 评分演算输出新增核密度项（kern）。

### 2026年8月14日 网络质量上报以丢包为主
- `network_quality_hint.smx` 升级到 1.1.5。网站异常事件以丢包为主：`choke` 未高于 `nqh_report_choke_limit`（默认 20%）不再上报异常；本地聊天提醒仍用 `nqh_choke_limit`（默认 5%）。
- 异常事件原因：超时单独记 `timing_out`；其余优先记 `loss`，其次 `ping`，`choke` 仅在高于上报阈值时记录。

### 2026年8月14日 玩家可见文本六语对齐
- `!xx` 状态行最后一项改为「版本」，不再误写成「电信服」；英语 Tank stall / HP return 与日语专家、连跳译名对齐。
- 内鬼与 Anti-Bait 提示按源码语义区分守点、拦截中、放行；日/韩/越补全漏翻并统一内鬼译名。
- 默认 Scripted HUD 玩家状态按客户端语言生成，表头「倒地」改为「倒地次数」。
- 黑白 Hint 走短语，并写明再倒地即死；`!ht` 菜单补日/韩/越；技能播报中文职业名与内鬼/统计对齐。

### 2026年8月15日 Actions 炸服修复
- 修复 `actions.ext` 销毁 Action 时把不存在的 user-data key 重新插入、且从不清理三组 Action 指针缓存的问题；Linux 扩展标记为 `3.7.6-anne.2`，销毁时改为真正移除 user-data、identity-data 与 actor 缓存。
- 修复 Actions 方法传播在没有监听器时仍为每个 Action 创建空的 pre/post listener 哈希项、销毁时只清空内层表却保留 Action 指针键的问题；同时补齐候选 Action 的 pending 标记清理。
- `ai_charger3` 升级到 1.0.1.7；`ChargerEvade` 的 `CommandABot(MOVE)` 延迟到下一帧执行，不再从 Actions `OnUpdate` 回调中同步重组 NextBot 行为树。

### 2026年8月15日 新玩家内鬼状态残留修复
- `infected_control.smx` 升级到 2026-08-15.1：玩家进入服务器时显式清理其 client slot 的内鬼登记。即使上一位占用该 slot 的玩家断线清理未完成，新玩家也默认按非内鬼处理，`join.smx` 能正常将误入感染者队的玩家转回旁观；玩家之后正常登记内鬼不受影响。

### 2026年8月15日 Scripted HUD 下一波状态修复
- `infected_control.smx` 升级到 2026-08-15.2，新增可区分击杀阶段、独立基础倒计时与 Anti-Bait 拦截的波次状态 native；旧 ETA native 保持兼容。
- Scripted HUD 升级到 1.4.4：只在基础倒计时阶段显示精确秒数，击杀阶段与 Anti-Bait 拦截显示明确的六语状态；2026-07 及更老版本没有状态接口时显示 `--`，不再展示误差约 8 秒的估算值。

### 2026年8月15日 Scripted HUD 内置 CS 击杀 HUD
- Scripted HUD 升级到 1.5.0：删除独立的 `l4d2_cs_kill_hud.smx` 和旧 kill HUD 投票，CS 风格击杀列表改为内置功能。每位玩家默认关闭，可在 `!hudmenu` 中独立切换，不依赖服务器级开关。
- 玩家开启击杀 HUD 后，SendProxy 只对该玩家接管引擎槽位 8–14（菜单显示为 HUD 9–15），这些槽位不再出现在该玩家的可配置槽位菜单中；关闭的玩家继续透传原生击杀列表，并保留自己的槽位配置。
- `!hudmenu` 重构为 CS 击杀 HUD、核心 HUD（1–4）、扩展 HUD（5–8）、更多 HUD（9–15）、屏幕布局和 HUD 2 字段等分组；击杀 HUD 开关和槽位配置均按玩家保存。

### 2026年8月15日 移除尸体溶解投票
- 删除各模式菜单中的“开关击杀溶解尸体”投票，以及 `cfg/vote/dissolve_on.cfg`、`cfg/vote/dissolve_off.cfg` 配置。

### 2026年8月19日 Anti-Bait 低血无药关断
- `infected_control.smx` 升级到 2026-08-19.1。全体站立生还者实血都低于 `inf_antibait_lowhp`（默认 40），且存活队员都没有医疗包、电击器、止痛药或针时，Anti-Bait 整机进入 `Paused`：残局容错已经很低，不再拦波或加压。倒地血不计入实血。阈值设为 0 可关闭。

### 2026年8月19日 Scripted HUD 恢复生还者「几特几秒」
- Scripted HUD 升级到 1.5.1。1.4.2 把 HUD2 的「特感数量/间隔」和特感血量、下一波倒计时、刷新队列一起当成旁观/特感情报藏掉了。`[N特M秒]` 只是房间公开配置（和 hostname 同一项），不是场上情报。现在生还者重新显示该字段，并与内置 CS 击杀 HUD 共存：击杀列表仍只占用该玩家的引擎槽 8–14。
- 特感血量、下一波倒计时、下一波刷新队列仍仅旁观/特感可见。

### 2026年8月20日 命中反馈叮叮叮套装更接近老 killsound
- `l4d2_hitsound.smx` 升级到 2.6.0。音效套装可选键收成三项：`headshot_kill`（爆头击杀专用音）、`stack`（同帧叠加/合并）、`apply_special_only`（选中时写入音效范围）。致死只由死亡事件播一声，不再为超杀补第二声；播放一律 `SNDCHAN_AUTO`。火、燃烧弹、`DMG_DIRECT`、爆炸和 `weapon_id==0` 的过滤不变。
- 音效套装现在统一设置爆头、命中、击杀、爆头击杀四项；玩家也可将爆头击杀单独设为 `0..N`（0=回退普通爆头音）。该套装ID和播放模式写入 RPG 表，并从旧 `SoundSelect.txt` 一次性迁移。删除重复的「覆盖图标一键开关」及 `sm_hitui`，图标套装 `0` 即为关闭。
- 套装 9「原叮投票插件」：爆头命中叮、爆头击杀钟、非爆头不响；选中后自动改为全部感染者。

### 2026年8月23日 命中反馈单项音效重构
- `l4d2_hitsound.smx` 升级到 2.7.0。音效套装改为“预设”：只应用该预设真实存在的成员，空成员自动关闭；套装 9 因此明确应用为爆头音与爆头击杀专用音，命中/击杀不再显示成已开启。
- 普通玩家现在可分别选择爆头、命中、击杀和爆头击杀的实际声音来源；每页只列出对应样本非空的选项，选中后立即试听。爆头击杀 `0` 继续表示跟随普通爆头音。
- 修复普通感染者 `infected_hurt` 扣血前事件导致最后一发额外播放命中音、管理员关闭单项却清空三项、偏好首载期间覆盖数据库、认证时序、快速连续保存乱序及动态总开关失效等问题；旧 DB/KV 值会在加载时规范化。本次重构不新增列；尚无 `hitsound_stack_mode` / `hitsound_headkill` 两列的数据库仍需执行既有的 `20260820_hitsound_personal_prefs.sql` 一次（可重复执行）。

### 2026年8月23日 公共音效库与全类型任选
- `l4d2_hitsound.smx` 升级到 2.8.0。将套餐配置中的 25 个非空引用按实际路径去重为 22 个稳定公共音效 `S01..S22`，套餐 1/3 的三条重复音频只保留一份；下载与预缓存也按唯一声音处理。
- 爆头、命中、击杀、爆头击杀四个单项菜单现在都显示完整公共音效库，任一声音均可用于任一事件并可即时试听。预设页直接显示四项实际映射，例如套餐 9 为 `[头:S21 中:关 杀:关 爆杀:S22]`。
- 旧 DB/KV 的正数套餐来源无需迁移；新的公共选择用 `-1..-127` 保存，因此四个音效列必须为有符号整数。仓库默认 schema 已符合要求；`20260823_hitsound_sound_catalog.sql` 可幂等修正误建为 `UNSIGNED` 的生产表。

### 2026年8月23日 帽子选项双层持久化
- `l4d_hats.smx` 升级到 1.47.0：帽子型号、穿戴开关、第一人称看自己、第三人称看自己、显示其他玩家帽子五项均写入 clientprefs Cookie，不再受 `l4d_hats_save 0` 阻止读取。
- `rpg.smx` 升级到 2.1.0：配置了 `databases.cfg` 的 `rpg` MySQL 时，以 `RPG` 表为主存储四项开关；MySQL 不可用或字段迁移失败时自动使用 clientprefs 的 SQLite 数据。旧账号仅在 Cookie 就绪后把 `NULL` 列迁移到 MySQL，避免默认值抢先覆盖。
- 每个重建的帽子实体都会持续挂载按观察者过滤的 `SetTransmit`；隐藏其他玩家帽子的设置跨回合立即生效。新增幂等迁移 `20260823_hat_preferences.sql`，插件也会自动补齐相同字段。

### 2026年8月20日 Tank 骑头判定补嵌模型
- `ai_tank3` 升级到 1.0.0.10。骑头仍以 `m_hGroundEntity == Tank` 为第一证据，避免把相邻高台/楼梯当成骑头。
- 地面实体不是 Tank 时，改为「水平碰撞投影重叠 + 脚向下 hull 实际打到 Tank」，用来覆盖嵌进模型、地面仍是 world 的骑头，不再用中心射线没撞墙当证据。

### 2026年8月19日 Tank 骑头与爬梯掉落
- `ai_tank3` 升级到 1.0.0.9。头顶卡拆成两类：站在 Tank 碰撞体上的骑头，以及够不着的高台停滞。
- 骑头不再等 2 秒停步，也不再拉黑换人。挥拳时对骑头者额外向上 `SweepFist`；持续 3 秒仍在头上则原地强制投石，不再要求先拉开 250。近距离投石直接瞄向目标，避免弹道公式在水平距接近 0 时除零。骑头时禁止跳砖。
- 高台停滞仍用 2 秒位移窗口。立案后有其他人则换目标（站着的优先，其次被控，再次倒地）；没有替代目标时原地投石，不再对同一人 `CommandABot RESET`（这是爬同一架梯子再掉下来的主因之一）。梯子附近禁止 RESET。
- Tank 在梯子上时把俯仰拉平，并按 `m_climbableNormal` 把朝向锁到梯子，减轻原版“爬梯时抬头看人然后掉下来”的循环。

### 2026年8月29日 控制类特感独立目标上限
- `SI_Target_limit.smx` 升级到 1.7：舌头 / 猎人 / 猴子 / 牛共用独立锁定上限，公式为「控制类预算 / 可动生还 + 1」。预算取已启用控制职业的 `z_*` / `inf_*` 上限之和，并钳在 `l4d_infected_limit` 内。Boomer / Spitter / Tank 不占这个池。
- `l4d_target_override.smx` 升级到 2.26：新增 `targeted_mask`，计数只统计控制类锁定，避免 Boomer 占坑。队首 ×2 与跑男放开上限保持原语义。
- Anne 各模式 `shared_settings.cfg` 显式写入 `SI_enable_option 53`。
- `l4d_target_override.smx` 升级到 2.27：新增 `L4D_TargetOverride_SetLastVictim`，供各特感 AI 插件把 `L4D2_OnChooseVictim` 通道的改靶结果登记进同一份锁定计数；并修复 `L4D_OnTargetOverride` forward 改写目标后计数不同步的问题。
- `SI_Target_limit.smx` 升级到 1.8：新增 `IsClassTargetLimited` native 与 `sm_targetlimit_status` 管理员调试命令；修复 1.7 源码更新注释提前闭合导致无法编译的问题。
- 账本统一接入特感 AI：`ai_hunter_2` / `ai_jockey_2` / `ai_charger3` 改靶前尊重控制类上限（新目标已锁满则不换靶），`ai_spitter_3` / `ai_boomer_3` / `ai_tank3` 改靶后登记账本；`ai_smoker3` 不改写目标无需接入。
- 人数自适应：公式在 4 人、5-8 人多人和单人残局下自动缩放——总容量恒为「控制类预算 + 可动生还人数」，永远大于场上控制类特感数；单人或少人时上限自动放开，不会出现特感找不到合法目标。
- 版本回滚配置 `Anne25-11` / `Anne25-10` / `Anne24-5` / `Anne23-1` 补回 `SI_Target_limit.smx` 加载（此前 `unloadall.cfg` 卸载后这些版本不再加载它，目标上限静默失效）。

### 2026年8月28日 Scripted HUD 槽位按队伍显示
- Scripted HUD 升级到 1.6.0。`!hudmenu` 每个槽位新增「显示队伍」子菜单，可任选生还/旁观/特感组合（至少保留一个），比如把某个槽位设成只在旁观时显示。选择随 Cookie 与数据库保存（`scripted_hud_prefs` 新增 `slot_team_masks` 列，自动迁移），旧偏好默认全部队伍显示。
- 敏感内容源的队伍白名单从硬编码改为 cvar `l4d2_scripted_hud_source_teams`（格式 `源:队伍掩码`，位 1=旁观 2=生还 4=特感）。默认 `2:5,7:5,13:5` 与旧行为一致——特感血量、下一波倒计时、刷新队列仅旁观/特感可见；改成 `13:1` 之类即可收紧为仅旁观。菜单里的「（旁观/特感）」标签改为按实际配置动态生成，六语翻译同步补齐。
- 被队伍限制隐藏的槽位不再向客户端下发文本（此前只是不渲染，字符串仍随网络数据传输）；换队即时刷新可见性。

### 2026年8月29日 AI Jockey 被推抑制修复
- `ai_jockey_2.smx` 升级到 2026.08.29。修复「推开猴子这一下反而武装惩罚分支」的漏洞：生还者最近一次挥推如果推中的是猴子自己，不再触发「推 CD 内直接扑」的惩罚加速；该机制只对真正浪费推（推空、推到其他特感）的生还者生效。
- 被推抑制时长不再复用 `z_jockey_leap_time`（Anne 配置为 0.4 秒），新增独立 cvar `ai_JockeyShovedCooldown`（默认 3.0 秒，对齐对抗规则中被推 Jockey 的 jumpcap 封锁标准时长）。抑制期内插件不做任何连跳/扑跳增强，并压制原生 AI 的扑技能按键，防止 0.9 秒硬直一结束就空中二次扑；猴子仍可正常移动逃跑。jumpcap 补丁的 AI 豁免与硬直配置维持不变。

### 2026年8月30日 Jockey 被推抑制按 AI 难度分档
- `ai_JockeyShovedCooldown` 接入动态 AI 难度：`dynamic_ai_difficulty.cfg` 六档分别为简单 `3.0`、普通 `2.5`、困难 `2.0`、专家 `1.5`、极限/音理 `1.0` 秒。切档由 `annehappy_dynamic_ai_difficulty.smx` 统一应用并在换档时恢复基线，不会残留。
- 插件默认值 `3.0` 即简单档强度，未加载动态难度插件的模式自动落在最宽松档。

### 2026年8月29日 AI 特感 path 连跳「飞天大跳」修复
- 修复 path 连跳偶发单跳飞出极远距离、像飞天一样的问题。根因有三：`ai_spitter_3` / `ai_boomer_3` 的起跳推速是「叠加到当前速度」且完全没有上限，长直路连跳时每跳 +100/+150 无限滚雪球；共享空中修正以起跳速度为下限整段滞空保速，撞墙被引擎减速后还会拉回尖峰值；推力向量带垂直分量（Boomer 朝高处路径点、Spitter 沿视线俯仰），叠加跳跃本身的 Z 速度形成「飞天」。
- `ai_spitter_3` 升级到 3.0.6，新增 `ai_SpitterBhopMaxSpeed`；`ai_boomer_3` 升级到 3.0.8，新增 `ai_BoomerBhopMaxSpeed`。叠加推速后按水平速度封顶，推力向量只保留水平分量，垂直高度交给跳跃本身；起跳安全检查使用的速度与实际推出的速度保持一致。
- 两个新上限遵循「Charger 上限 +200」的规则：插件默认值 1000（= `ai_charger3_bhop_max_speed` 默认 800 + 200）；动态 AI 难度 `dynamic_ai_difficulty.cfg` 六档分别写入 600 / 600 / 700 / 800 / 1000 / 1000（对应 Charger 每档 400 / 400 / 500 / 600 / 800 / 800）。
- 共享模块 `ai_path_movement.inc`：`AIPathMovement_BeginPathHop` 新增最大速度参数，空中修正维持的速度不再超过各特感自己的连跳上限，外力推出的速度尖峰不会被整段滞空保持。
- `ai_smoker3` 升级到 1.0.1.3、`ai_tank3` 升级到 1.0.0.11：起跳那一帧同样按 `ai_smoker3_bhop_max_speed` / `ai_tank3_bhop_max_speed` 限速（原来只在空中帧限速，起跳瞬间可超限）。`ai_charger3` 升级到 1.0.1.8，其地面/Direct 连跳原本已有封顶，本次把上限登记进共享空中修正。
- 重新编译：`ai_smoker3.smx`、`ai_boomer_3.smx`、`ai_spitter_3.smx`、`ai_tank3.smx`、`ai_charger3.smx`。Jockey 每跳本就有 400+80 封顶、Hunter 无连跳逻辑，无需改动。

### 2026年8月30日 Tank 各难度连跳上限下调
- 动态 AI 难度中 `ai_tank3_bhop_max_speed` 各档整体下调 200 并封顶 800：简单 500、普通 600、困难 700、专家 800、极限 800（850 触顶）；音理档保持 1000。纯配置调整（`dynamic_ai_difficulty.cfg`），无需重编译；插件默认值（不走动态难度时）维持 1000。

### 2026年8月30日 内鬼登记可取消与内鬼 Tank 移除
- `infected_control.smx` 升级到 2026-08-30。新增 `!itcancel`（等价 `!neiguicancel`）：波次释放前可随时取消内鬼登记；已有登记时再开 `!it` 菜单只显示「取消内鬼登记」项；取消后不再立即用 AI 补发该槽位。释放窗口已开启（SpawnAllowed）后不可取消，会提示登记窗口已关闭。
- 内鬼类型移除 Tank：可选类型改由当前刷特池决定，Tank 不再可登记；`inf_traitor_class_mask` 的默认值与上限仍是 127（bit 64 保留只为回滚兼容，实际不会生效），`z_max_player_zombies` 不再为内鬼 Tank 预留额外槽位。
- 内鬼可选类型改为与当前刷特池取交集：被 `inf_*_limit 0` 关闭的职业不可登记；allcharger / allhunter 模式下只能登记 Charger / Hunter。
- `inf_traitor_max_slots` 生效值钳制为 `l4d_infected_limit - 1`，保证每波至少留一个 AI 刷特预算。内鬼自动连跳改由 OnPlayerRunCmd 通道处理（内部重构，行为不变）。usage 与菜单文案六语翻译同步更新。
- 版本回滚配置 `Anne26-07` / `Anne25-11` / `Anne25-10` 补回 `smart_ai_rock.smx` 加载（此前 `unloadall.cfg` 卸载后回滚版本缺失 Tank 智能投石）。

### 2026年8月30日 Charger 持枪贴脸先锤后撞
- `ai_charger3` 升级到 1.0.1.9。连跳进 `ai_charger3_bhop_min_dist`（默认 100）后，持枪目标视为保命中：不再概率等待，冲锋窗口也不再被压到 36–95。
- 若爪击距离内两锤之内目标跑不掉，先锤两下再撞；锤不到、对方正在后撤、或锤击超过 2.5 秒，改为直接冲。霰弹仍是进 100 立刻撞。近战博弈不变。
- 重新编译：`ai_charger3.smx`。

### 2026年8月30日 高特刷点排斥放宽
- `infected_control.smx` 升级到 2026-08-30.1。高特时后半波容易被「生成后排斥」挤出近带：核密度把已经贴脸的存活特感也当成排斥源，且不随特感上限缩放；硬分散半径又按上限缩放，高特时反而收得更紧。
- 距任意生还者不足 400 的存活特感不再计入核密度。特感上限缩放从分值挪到核半径上（`inf_spawn_kernel_radius` × 缩放系数）：低特推得开、高特只防叠，避免高特时整条曲线一起压平而失去区分度；`inf_spawn_kernel_points` 默认从 30 提到 50。
- 扇区分散轴整套删除（`recentSectors`、波内扇区配额、`inf_spawn_sector_quota_bonus`），方向偏好统一由连续战术几何分表达，分散度分只剩核密度一项。
- 硬分散改为固定半径，不再随特感上限或波内占用缩放——这一条只回答「能不能刷在这」；`inf_spawn_sep_radius` 默认从 120 降到 100。波次时序契约不变。

### 2026年8月30日 AI 反应时间六档统一

- `dynamic_ai_difficulty.cfg` 里 `z_acquire_far_time` / `z_acquire_near_time` 从简单到专家四档的 `5.0 / 0.5` 改为 `0.0 / 0.0`，与本来就是 `0.0 / 0.0` 的极限 / 音理档一致。目标锁定延迟不再作为难度轴，难度差异全部由各职业行为 cvar 表达。
- 纯配置调整，无需重编译。`docs/annehappy_dynamic_ai_difficulty.md` 的「反应时间」行同步更新。

### 2026年8月31日 提交前审核修复

- 补编译 `ai_charger3.smx`：此前产物停在 1.0.1.8，1.0.1.9 的「先锤后撞」、持枪保命中区 `resolveChargeCommitDist`、控制类上限改靶闸和连跳上限登记都没进二进制，跑的仍是已经删掉的概率冲锋逻辑。
- 修 `ai_boomer_3` / `ai_spitter_3` 推力归一化的除零：水平分量为零时（目标正上 / 正下方、视角俯仰 ±90）归一化会退化成纯垂直向量，等于把特感直接推上天——正是本次要修的「飞天」的另一条触发路径。新增共享的 `AIPathMovement_NormalizeHorizontal()`，零向量时跳过本次推力。
- `getChargerClawRange()` 的缓存改为随换图失效，且读到越界值时不写缓存：原实现用函数内 `static` 永久缓存，若首次调用早于武器脚本装载，70.0 兜底值会被锁死到进程结束。
- `spechud` 的 `FillTankInfo` 改用定长数组，去掉 HUD 绘制路径上每次构建面板都做的 `new int[MaxClients]` 堆分配。
- `sm_navtest` 在目标生还者不可用时改用 `GetTargetAnchorPos` 兜底，不再拿候选点跟自己比高度（高度分恒为 0），顺带修掉 `targetEye` 未初始化。
- 五个特感 AI 插件在 `#include <si_target_limit>` 之后补回 `#define REQUIRE_PLUGIN`，与 `ai_tank3.sp` 一致，把可选依赖限制在这一条 include 上。
- `si_target_limit.inc` 传递包含 `l4d_target_override` 时保持调用方的 `REQUIRE_PLUGIN` 状态，避免第三方插件被静默塞进一条硬依赖。
- 清理 `infected_control.sp` 中扇区系统删除后残留的 5 个无引用宏，并订正 `PEN_LIMIT_SCALE_LO` 的注释。
- `.gitignore` 去重，并删掉已被 `/test_results` 覆盖的 9 条具体路径。
- 补齐 `anne_server_redirect` 的 jp / ko / vi 三语翻译，与其余 Anne 插件的六语覆盖对齐。
- 文档订正：`README_SPAWN_ARCHITECTURE.md` 的分散度两条、`annehappy_dynamic_ai_difficulty.md` 的反应时间行 / Tank 行 / 新增的两个连跳上限 cvar、`ai_charger3/readme.md` 里仍在描述概率冲锋的四处。顺带修正五档表里 Charger 连跳速度（旧文档写 45/60/75/90/150，配置实际是 40/50/60/70/100）。

### 2026年9月1日 2026-08 AI 平衡调整

- `ai_charger3` 升级到 1.0.1.10。新增 Charger 专用 CVar `ai_charger3_air_speed_floor_ratio`（默认 0.50）：Path / Direct 起跳时把空中方向修正登记的 hopSpeed 改为实际起跳速度乘此比例，`m_flLastHopSpeed` 仍保留真实起跳速度。
- 动态难度六档削弱 Charger：加速度 30/40/50/60/80/100，上限 400/400/400/500/700/700，空中插值 0.10/0.15/0.20/0.25/0.30/0.40，转向损速 0.50/0.39/0.325/0.26/0.195/0.13，保速下限 0.50/0.60/0.65/0.70/0.80/0.80。简单档损速取现有硬上限 0.50。
- `ai_spitter_3` 升级到 3.0.7。新增 `ai_spitter3_air_spit`（默认 0）：仅极限与音理档为 1，允许 AI Spitter 空中吐痰；简单到专家禁止空中吐痰，地面吐痰照常且不会被插件带起跳。不限制玩家 Spitter。
- Smoker `tongue_fly_speed` 六档全部显式为 1000（极限/音理由 1200 下调）。
- 重新编译：`ai_charger3.smx`、`ai_spitter_3.smx`。

### 2026年9月1日 Charger 先锤后撞按键与博弈修复
- `ai_charger3` 升级到 1.0.1.11。持枪贴脸挥爪和围殴被控目标改回 `IN_ATTACK2`（左键是冲锋能力），原先按 `IN_ATTACK` 会罚站 2.5 秒一拳不出。
- 持枪组合技只在目标没盯着自己、Charger 血量高于近战斩杀线、且对方没有换弹/推 CD 时才开锤，避免 500 血贴脸站桩挨枪。
- 两锤预测改为只计算第二锤的 0.85 秒后撤；保命中冲锋下限钳在 110，横向速度 ≥ 150 时不再抬高 commit 距离。
- 挥拳计数新增有效基线标志，`m_flNextPrimaryAttack` 初值为 0 或爪武器短暂不可用时也不会漏记第一拳；爪距属性装载失败时每图最多间隔重试 3 次，避免每帧重复 native 查询和刷 Left4DHooks 错误日志。
- 重新编译：`ai_charger3.smx`。

### 2026年9月1日 AI Smoker 速清冷却与逃跑修复
- `ai_smoker3` 升级到 1.0.1.4。舌头命中后被砍断/速清时，Actions 扩展会结束残留的 `SmokerTongueVictim`，保留原生 `SmokerRetreatToCover`，并在回调栈外下达一个远离受害者的 Nav 移动命令；技能恢复后 RESET 回原生 AI。事件延后一帧确认 `m_tongueVictim` 已清空，不会把拉到面前转绞杀误判为速清。
- Anne、硬核、喷子和 Alone 模式恢复加载 Zonemod 的 `l4d2_tongue_timer.smx`。生还者速清后的冷却至少 4 秒；Tank 伤害速清 Anne 系模式下调为 1 秒（Zonemod 上游仍为 8 秒），避免 AI Tank 的拳/石头误伤反而重罚自家 Smoker；拉空仍按 `tongue_miss_delay`，简单到专家 7 秒、极限/音理 3 秒，正常命中松舌仍为 `tongue_hit_delay 13`。
- `l4d2_tongue_timer` 升级到 1.3-anne.1：按受害者记录实际拉人的 Smoker，Tank 速清不再误把 8 秒冷却加给场上第一只 Smoker；任一舌头松开也只清理对应关系，支持多 Smoker 同时拉人。
- 重新编译：`ai_smoker3.smx`、`l4d2_tongue_timer.smx`。

### 2026年9月2日 Scripted HUD 显示语言菜单

- `l4d2_scripted_hud` 升级到 1.7.0。`!hud` 菜单新增「语言」项，也可以直接用 `!lang` / `!hudlang` 打开，在「跟随游戏语言」、English、简体中文、繁體中文、日本語、한국어、Tiếng Việt 之间切换。菜单只列出 `languages.cfg` 里服务器真正认识的语言，缺的条目直接不显示，而不是选了没反应。
- 选择按 SteamID 存进 `scripted_hud_prefs` 新列 `lang_code`，同时写一份独立 Cookie `l4d2_scripted_hud_lang_v1`，沿用其余 HUD 偏好那套 revision 合并规则，换服、重连、数据库暂时不可用都能接上。
- 语言通过 `SetClientLanguage` 生效，所以 HUD、HUD 菜单，以及其他插件发给这名玩家的聊天翻译会一起切过去。SourceMod 在客户端改设置时会重新读一次 `cl_language`，因此每次构建该玩家的 HUD 时会顺带校验并重新写回这个覆盖值。
- `!hud` 里的「恢复默认设置」不会重置语言——那一项决定的是菜单本身用什么语言显示，重置掉会让人读不回来；要还原用语言菜单里的「跟随游戏语言」。
- 已知限制：HUD2 的模式标签（`[普通药役]` 等）和 AI 难度名仍是全局共享的硬编码中文，不随这个设置切换。
- `docs/plugin_commands.md` 补上 `sm_hudlang` / `sm_lang` 两条。
- 重新编译：`l4d2_scripted_hud.smx`。

### 2026年9月2日 spechud 坦克面板修复

- `spechud` 升级到 3.10.1。坦克面板（tankhud）只发给旁观者和特感玩家，撤掉之前为 versus_coop 加的生还者接收分支；也去掉了试图用 `CancelClientMenu` 在转队时收回面板的代码——SourceMod 这个函数只清服务端状态、不会给客户端发包，radio 面板还是要等 3 秒超时自己消失，那段代码没有实际效果。
- 修复 AI 坦克目标一直显示「搜索中」：原先只读 `l4d_target_override` 记录的受害者，但坦克实际改靶走的是 left4dhooks 的 `L4D2_OnChooseVictim`（`ai_tank3`、`SI_Target_limit` 都在这条通道上），target_override 里经常是空的。现在 spechud 自己监听 `L4D2_OnChooseVictim` 按 userid 缓存每只坦克最近选中的目标，target_override 有记录时仍然优先。
- 坦克面板文案全部改走翻译文件，并按每个接收人的客户端语言逐个构建；服务器默认语言为 `chi`，未匹配语言的玩家看到中文。新增短语补齐 en/chi/zho/jp/ko/vi/es 七份 `spechud.phrases.txt`。
- `scripts/spcomp-docker.sh` 改为 tar 流式把源码送到远端、smx 从 stdout 传回本地，不再依赖 bind mount。默认通过 SSH 在 `pve-yma` 主机上原生运行 spcomp64（`SPCOMP_SSH_HOST` 可改主机），`SPCOMP_BACKEND=docker` 切回 docker 容器；本地 Mac 无 docker daemon 也能编译。
- 重新编译：`spechud.smx`。

### 2026年9月2日 特感目标上限联动修复（infected_control / SI_Target_limit / l4d_target_override）

- `infected_control.smx` 升级到 2026-09-02.1。修复跑男状态只在开启时通知外部的回归：跑男解除（归队、波次/回合重置、机关事件）时现在会发 `OnDetectRushman(0)`，`SI_Target_limit` 不再在一次跑男之后整张图停留在「全体放开目标上限」。解除带确认窗口：新增 `inf_antibait_runner_off_confirm`（默认 2.3 秒），跑男只是回到判定阈值以内（差距缩小、队友靠近）需要持续满足这么久才解除，避免队友短暂追上又拉开时目标上限反复开关；跑男死亡/倒地/被控/掉线仍立即解除。波次重置不再单独清掉 `gAB.runner` 而留下 `gST.bPickRushMan`，两处跑男状态保持一致。
- 刷特侧容量口径升级为「剩余名额」：刚刷出、还没跑过 ChooseVictim 的特感会按导向目标记一笔待锁定预留（账本登记或 2.5 秒后释放），同一帧连刷多只不再全部导向同一个人；随机选目标改为按剩余名额加权，队首 ×2 自然拿到更高权重。
- 传送补位队列的职业若活体额度已被普通队列/内鬼预留占满，改为换成还有额度的职业继续补位；所有职业都满时整体退避 1 秒，不再逐帧空转。
- `SI_Target_limit.smx` 升级到 1.9。新增 `SI_target_rushman_scope`（默认 1）：跑男时只放开跑男本人的按人上限（`SetTargetedCap`），其余生还者保持正常保护；0 为旧行为（全体抬到特感总上限）。`SI_target_enable` 现在真正生效（关闭时清空 target_override 的 targeted 选项，所有 native 返回不限制）。上限重算改为算一次、推一次，不再对 66 个槽位各推一遍职业级选项；手动模式初始化也会推送。补齐 `survivor_rescued` / `defibrillator_used` / `player_team` / 生还者 `player_spawn` 触发点，并每秒校验一次：可动人数变化或 target_override 重载配置（`sm_to_reload` 会把 targeted 归零）导致的漂移自动纠正。infected_control 重载后不再重复挂钩 `l4d_infected_limit`；`si_target_limit.inc` 里的库名改为与 `RegPluginLibrary` 一致的小写。
- `l4d_target_override.smx` 升级到 2.28。新增 ChooseVictim 的 post detour：pre 阶段把决定交回游戏时（type=1 视野内没人、职业未启用覆盖、forward 返回 Handled）也把引擎选中的受害者登记进 targeted 账本，`GetValue(VALUE_INDEX_TOTAL)` 不再系统性低估；`SetLastVictim` 登记的目标会保留 wait/dist 语义而不是下一次调用就丢掉重选；修复 forward 返回 Plugin_Handled 时 ArrayList 句柄泄漏。
- 重新编译：`infected_control.smx`、`SI_Target_limit.smx`、`l4d_target_override.smx`。

### 2026年9月3日 特感连跳第一跳不再加速

- 定位：共享空中修正 `ai_path_movement.inc` 本身从不加速（只把速度托底到不高于起跳速度、转向还扣速），四只特感看起来「第一跳在空中突然提速」全部来自离地那一帧：Path / Direct 起跳直接把速度替换成 `跑速 + 整份加速度`（Charger 250→350，+40%；Boomer 175→325，+86%，且 `ClientPush` 还会把 ≤250 的速度硬抬到 251），而不是像人类连跳那样落地才涨。
- `ai_path_movement.inc` 新增连跳链跟踪：`AIPathMovement_NotifyGrounded` 在地面或梯子上每帧尽早登记，离开地面至少 0.1 秒后重新踩地即记为一次落地——不区分插件起跳、引擎跳跃还是沿路径走下落差，高处坠落同样算落地且不设滞空上限，落下来带着的速度照常保留并在落地那跳追加加速度；`AIPathMovement_GetHopImpulse` 只在「落地后 0.15 秒内再起跳」时返回完整加速度，从地面直接起跳的第一跳返回 0，只改方向不加速；`AIPathMovement_MarkHopStart` 在每次起跳时消费掉落地授权（`BeginPathHop` 内自动调用），引擎拒跳后下一帧仍站在原地中间没有离地，不算落地，原地反复尝试起跳不会每帧白拿加速度。梯子按地面处理，爬完梯子之后的第一跳不加速。
- `ai_charger3` 升级到 1.0.1.12：Path 与 Direct 地面起跳改用落地加速，冲锋前最后一跳登记起跳以便回到接近状态后接上链；新 Charger / 重生时重置连跳链。调试日志补上地面速度与是否落地跳。
- `ai_tank3` 升级到 1.0.0.12：普通连跳（前/后/侧向冲量）与 Path 前瞻连跳同样改为落地加速；回合开始与进服时重置连跳链。
- `ai_boomer_3` 升级到 3.0.9：推力改为落地追加；起跳速度先构造再统一用于路线检查与 Teleport（原来路线检查只看单独的推力向量，第一跳没有推力时会退化成零长度检查）；251 最低连跳速度只在真正追加推力的那一跳兜底，不再借它给第一跳偷偷加速。
- `ai_spitter_3` 升级到 3.0.8：推力改为落地追加，`spitterDoBhop` 直接写回已通过路线检查的起跳速度，不再在 Teleport 前重新算一份。
- 四个插件的加速度 cvar 描述同步改为「落地后紧接着再起跳时追加，从跑动直接起跳的第一跳不加」。整条加速链只是整体后移一跳，上限、空中修正与转向损速逻辑不变。
- 重新编译：`ai_charger3.smx`、`ai_tank3.smx`、`ai_boomer_3.smx`、`ai_spitter_3.smx`。

### 2026年9月3日 特感连跳第一跳加速度比例 + 梯顶误判修复

- 新增「第一跳加速度比例」cvar：`ai_charger3_bhop_first_hop_ratio`、`ai_tank3_bhop_first_hop_ratio`、`ai_BoomerBhopFirstHopRatio`、`ai_SpitterBhopFirstHopRatio`，范围 0.0–1.0。从跑动直接起跳的第一跳拿到 `加速度 × 比例`，落地后紧接着的起跳仍拿完整加速度；0 即上一条的「第一跳不加速」，1 等于旧行为。共享 `AIPathMovement_GetHopImpulse` 增加可选参数 `firstHopRatio`，默认 0 保持兼容。
- 为什么要这个旋钮：第一跳不加速造成的起链滞后 ≈ 0.75 秒 × (1 − 比例) × (连跳上限 − 跑速)，与加速度大小无关，调 `BhopSpeed` / `impulse` 无法补偿；而高档上限更高，被削得反而最多（音理档 Charger 0.48 秒、Boomer 0.62 秒，简单档只有 0.28 / 0.53 秒），难度阶梯是反的。
- 动态 AI 难度 `dynamic_ai_difficulty.cfg` 六档写入：Charger、Boomer、Spitter 统一 0.2 / 0.3 / 0.4 / 0.5 / 0.6 / 0.8，Tank 0 / 0.2 / 0.4 / 0.6 / 0.8 / 1.0（Tank 是被削最轻的职业，起链只多一跳，音理档直接保留旧的第一跳满加速）。修正后滞后随档位单调递减（音理档 Charger 0.10 秒、Tank 0 秒、Boomer 0.12 秒、Spitter 0.12 秒）。除 Tank 外顶档不给满 1.0，避免 Boomer / Spitter 250 推力的「第一跳突然加速」原样回来。插件默认值按音理档取 0.8 / 1.0 / 0.8 / 0.8，与这四个插件其余 cvar 默认值接近顶档的惯例一致。
- 修复梯顶 dismount 误判落地：`AIPathMovement_NotifyGrounded(client, onLadder)` 记录上一次登记是否在梯子上；爬到梯顶时引擎有一小段既不在梯子也不在地面的 dismount，之后踩地不再算落地，爬完梯子后的第一跳不会白拿一份加速度。四个插件全部传入 onLadder。
- `ai_boomer_3` 升级到 3.0.10：地面/梯子登记前移到 `m_customAbility` 无效的提前返回之前，否则那一帧漏登记会把站在地上的 Boomer 误判成滞空落地；`round_start` 同步重置连跳链。
- `ai_spitter_3` 升级到 3.0.9：挂接 `player_spawn` 重置连跳链，与 Boomer / Charger 对齐。
- `ai_charger3` 升级到 1.0.1.13、`ai_tank3` 升级到 1.0.0.13：Path / Direct / 博弈后跳（Charger）与普通 / Path 连跳（Tank）起跳后都调用 `AIPathMovement_MarkHopStart` 消费落地授权，与 Boomer / Spitter 一致。
- 重新编译：`ai_charger3.smx`、`ai_tank3.smx`、`ai_boomer_3.smx`、`ai_spitter_3.smx`。

### 2026年9月4日 刷点回退 Director 兜底修复（infected_control + anne_spawn_accel 1.5.0）

- **问题**：2026-09-02.1 上线后大量特感改走 Director API 兜底、刷点散。云8/云4 两台空服的 5% 矩阵 A/B 复现并定位：默认名额下差异不大（云8：1.24% vs 0.88%；云4：4/480 vs 0/480），但名额收紧到生产常见的"上一波活体还占着账本"的状态后立刻爆开——云8 `SI_target_limit_manual 2` 下 12.78% vs 基线 1.94%，云4 同配置 80/480（16.7%）vs 基线 0/480。单变量隔离：换回 target_override 2.27 反而更差（14.44%），只换回旧 infected_control 立刻回落到 2.22%——罪魁是 infected_control 新加的「待锁定预留」把名额瞬间扣光，`SpawnAccel_CollectEligibleTeamTargets()` 按容量硬剔 owner 直到集合为空，`spawn_core.inc` 在 owner 集合为空时**静默**返回 `SpawnSearch_Exhausted`（无日志、`ownerCapacity` 恒为 0），`TryNormalSpawnOnce` 每帧 `band++`，10 帧内走完全部 Nav 分层直接进 Director。`inf_spawn_nav_band_timeout` 那条 3 秒超时完全没参与。
- **扩展 `anne_spawn_accel` 升级到 1.5.0**：团队快照仍按完整队伍构建/缓存，但额外保留每名生还者一层有向距离场；新增 `AnneSpawn_NavCandidatesCollectTeamEx(..., excludedClients, excludedCount)`，分页取候选时把已满的生还者传进去，扩展按"其余生还者里最近的那个"逐行重算距离与 owner，只被排除者可达的行直接跳过；排除集合变化不重建快照、不 Pending。全员都满时按无排除处理。Linux 32 位 .so 在 pve 上用 Docker（Ubuntu 22.04 + hl2sdk-l4d2 + SM 1.12 + AMBuild）构建，`nav_graph_test` 通过。首版构建动态链接了新 GCC 的 libgcc（需要 `GCC_7.0.0` 符号版本），srcds 强制使用 Valve 自带的老 `bin/libgcc_s.so.1`，真机 `dlopen` 失败且 `sm exts unload/load` 会静默复用常驻的 1.4.4 镜像——已在 `AMBuilder` 加 `-static-libgcc` 重建（新 .so 不再依赖 libgcc_s，`readelf -V` 无 GCC_*/GLIBCXX_* 需求）；换扩展后必须用 `sm exts info` 核对版本，必要时重启容器。Windows .dll 未重编（老扩展下插件自动退回"不排除"）。
- **`infected_control.smx` 升级到 2026-09-04.1**：团队 owner 集合只看存活/可动，容量不再决定成员资格；排除列表在 `EnsureCursor` 时算好，变化只重新分页；热循环只跳过被显式排除的 owner，不再直接看 `IsAtCapacity`；`IsAtCapacity` 硬口径只看 target_override 真实账本，预留只进 `ChooseTargetSurvivor` 的加权（TTL 2.5→1.5 秒，且只对控制类职业记账）；commit 不再让团队集合缓存失效；早退路径新增 `[FIND EARLY-EXHAUSTED]` 节流日志与计数。
- **验证**：云4（4 图 × 10 个进度点，12 SI）新版在默认名额与收紧名额下均为 480/480 Nav 直刷、0 次 Director，波次耗时均值 245ms（基线 249ms），线上版同配置 80 次 Director；云8 全量 1083 格（`docs/infected_control_refactor/NAV_WAVE_MATRIX_20260904_TEAM_EXCLUDE_FULL.md`）12984/12984 零缺失，Nav 99.445%，Director Range 118→72，`[FIND EARLY-EXHAUSTED]` 与 `ownerCapacity` 全程 0，均值 364.6→332.4ms。注意这两轮因上述装载问题实际都跑在扩展 1.4.4 上，验收的是插件侧修复在老扩展下的"不排除"退回路径。重建后的扩展 1.5.0 在云8 以临时文件名装载、正式路径覆盖后 `docker restart` 两次核对 `sm exts info` 均为 1.5.0（`docs/infected_control_refactor/NAV_WAVE_MATRIX_20260904_TEAM_EXCLUDE_EXT150.md`）：名额收紧复现 480/480 Nav、0 Director（线上版同组 80/480），全量 1083 格 12906 Nav / 77 Director、均值 359.8ms，与 1.4.4 那轮在噪声范围内持平、相对 08-26 基线的收益全部保住。默认名额下每人容量 5、没人会满，排除列表恒为空，这份矩阵只能证明 1.5.0 无回归，量不出快路径收益；且 1.5.0 下被排除 owner 的候选在 native 内改归属，热循环 `ownerCapacity` 恒为 0 属正常，改看新增的 `[TEAM EXCLUDE]` 日志。测试后云4/云8 均已恢复生产文件（哈希核对）、cvar 复位。
- 刷特时序（击杀阶段 + 独立 16 秒倒计时 + Anti-Bait）本次及 09-02 均未改动；体感"变成固定 24 秒"是远处兜底刷出的特感迟迟不死、提前启动条件达不到的副作用。
- `scripts/run_nav_wave_matrix.py`：看守狗重启 srcds 后只重载 infected_control 和夹具、静默漏掉 `SI_Target_limit`/`l4d_target_override`（云8 首次全量因此作废重跑）。现在把这两个记为伴随插件：矩阵开始时在运行的，恢复时按加载顺序在 infected_control 之前重新加载。
- 重新编译：`infected_control.smx`；重新构建：`anne_spawn_accel.ext.2.l4d2.so`（`-static-libgcc`）。
### 2026年9月8日 Charger 近战博弈抽搐与无限对峙修复（ai_charger3 1.0.1.14）

- **现象**：牛残血、生还者手持近战时，牛在博弈带里「按一下马上停止、按一下马上停止」地抽搐，而且可以无限对峙下去。
- **抽搐的直接原因**：`maintainMeleeBaitDistance` 是个 bang-bang 控制器——`dist < baitZoneMin` 满速后退、`dist > baitZoneMax` 满速前进、中间 35 单位死区每帧 `TeleportEntity` 把水平速度硬清零。误差 1 单位和 30 单位都用 `runTopSpeed`，牛 3~5 个 tick 就穿过整条带，于是稳定收敛成「全速蹦出去 → 速度瞬间归零 → 玩家逼一步 → 再蹦」。
  - 距离控制改为**迟滞 + 比例 + 最短驻留**：一旦开始移动就走到博弈带中心才松手（方向翻转要跨半个带宽）；速度按到带中心的误差线性缩放，误差达到 `BAIT_MOVE_SPEED_RAMP` 才用满速，下限 35%；同一方向至少维持 `BAIT_MOVE_HOLD_TIME`（0.25 秒）。
  - 死区内不再硬清零，改为逐帧 0.7 衰减，观感上是滑停而不是卡停。
  - 后跳落地后加 0.45 秒锁定，期间不允许距离控制立刻掉头前进，堵掉「后跳出去 → 落地即前进 → 又太近 → 再后跳」的每帧互搏。
- **紧急后跳阈值倒挂**：紧急线原来写死 `melee_range + 20`（90），落在了博弈带（85–120）**内部**——博弈带最里面 5 个单位永远处于「紧急」状态，死区在那一段被紧急后跳直接压过，牛刚退到 85 就立刻又被判定要后跳。现在紧急线压到博弈带内侧（`melee_range + min(20, baitZoneMinRange × 0.5)` = 77.5），整条 35 单位的博弈带才真正可以站住。
- **兜底强冲从来没生效**：`isTargetVulnerable` 里那条 `ai_charger3_bait_max_duration`（7 秒）兜底挂在 Bait 状态的 `getStateDuration` 上，而状态 `startTime` 每次 `transitionTo` 都会重置——后跳一次就飞出 Bait 退出线，走一轮 Bait → Approach → Bait 就把计时清零，僵局因此可以无限持续。现在僵持计时改为绑定「目标 + 连续近战博弈」，只要两次近战博弈间隔小于 2 秒就继续累加，Approach ↔ Bait 的来回抖动不清零。
- **残血牛的决策空间**：`shouldChargeInMeleeBait` 的三条路里，「血量高于近战斩杀线」这条在大削之后恒假，`isTargetVulnerable` 内部对近战目标嵌的又是同一个血量判断，只剩「玩家扭头」一条。`isTargetVulnerable` 里确实有一条通用的攻击间隔判断，但它对所有武器统一用「下次攻击 > 现在 + 0.5 秒」，可用窗口 = 武器挥击间隔 − 0.5 秒——挥击间隔越短窗口越窄，快速近战（挥击间隔 ≤ 0.5 秒）窗口直接是 0，一次都不会触发。现在新增一条**抓挥空后摇**，对近战目标单独用 0.2 秒阈值，每种近战都能留出实打实的窗口，残血牛也有一个凭本事进场的机会。
- **僵持升级阶梯**：超过 `ai_charger3_bait_max_duration` 后按 诱骗 → 强冲 → 换目标 逐级升级。诱骗是主动往里顶一下逼目标出刀（顶到紧急线就交回常规逻辑后跳拉开），把「进一步退一步」变成有节奏、有目的的假动作，目标挥空后由上一条抓后摇冲锋；诱骗次数用完就强冲——撞倒一个人再被砍死是划算的，站在原地抖不划算。技能在 CD 只是「现在还撞不了」，不算无解，不会因为 CD 就换人。
- **新增 cvar**：
  - `ai_charger3_melee_bait_orbit`（默认 1）：博弈带内沿目标切向绕圈代替原地站定，把「原地抽搐」变成「绕着你转圈找机会」；绕圈方向被墙挡住会换向重试，两个方向都不安全时老实站住而不是把控制权交回原生寻路（交回去 PathFollower 会直接把牛往人身上送，反而更抖）。设 0 恢复原地站定。
  - `ai_charger3_melee_bait_stalemate_switch`（默认 0）：僵持阶梯最后一级，技能就绪却依然撞不过去（高度不可达 / 冲锋路径被挡）时改打别人。默认关闭，先观察前面几项的观感再决定要不要开。
  - `ai_charger3_melee_bait_blacklist_dur`（默认 10.0）：因僵持放弃某个目标后的选目标黑名单时长。没有这个黑名单，`L4D2_OnChooseVictim` 按距离会立刻把同一个近战玩家选回来（他往往就是最近的那个），换目标本身又变成新的抖动。黑名单只是偏好，极端情况下 `getClosestSurvivorAndValid` 不看黑名单，保证不会没有目标。
- 重新编译：`ai_charger3.smx`。

### 2026年9月8日 Charger 近战后跳正常化（ai_charger3 1.0.1.15）

- **现象**：连跳接近拿近战的生还者时，牛会在空中突然减速停住再竖直掉下来；落地后跳的速度也对不上，普通玩家做不出那种后跳。
- **空中急停**：Approach 进近战博弈区、以及 Bait 里非后跳的空中帧，会把水平速度 `TeleportEntity` 清零，只留下落。玩家做不到空中把 400 速瞬间抹掉，所以看起来像物理学不存在。现在这两处都不清水平速度，这一跳按动量落地，落地后再后跳。
- **后跳速度**：原先按生还者追速 × 1.2 叠在跑速上，一跳就能到 400+。改成和 Path / Direct 连跳同一套：已有的远离分量留下，朝目标飞来的速度转身时丢掉，再加落地加速度，并用连跳上限封顶。
- 重新编译：`ai_charger3.smx`。

### 2026年9月9日 Charger 连跳分档削弱（仅配置，无插件改动）

- **为什么只动连跳**：牛的跑速和生还者一样是 220，它能不能压到人身上完全靠连跳。所以连跳参数就是牛的压制力本身，而且这一整套都只改「怎么跳」，不改「跳不跳」——牛看起来仍然在主动扑人，只是更好打、更容易被躲开，不会变成站着发呆的傻牛。全部改动都在 `dynamic_ai_difficulty.cfg` 六档里，插件源码和 smx 行为不变，**音理档（level6）的取值全部等于插件默认值，与改动前完全一致**。
- **侧向连跳（性价比最高的一项）**：`ai_charger3_bhop_strafe_mindeg` / `maxdeg` 六档 8~18 / 14~28 / 20~38 / 25~46 / 28~52 / 30~55 度。振幅是 `tan(random(mindeg, maxdeg))`，30~55 度对应 0.58~1.43，压到 8~18 度只剩 0.14~0.32，牛的进场路线基本变成直线。它一点没变慢，只是不再靠 S 形蛇皮躲枪线，**枪法好的人在它进场路上就能打死它**。配合 `ai_charger3_bhop_strafe_mindist` 六档 800 / 700 / 600 / 500 / 420 / 400，低档位等于「只有很远才蛇皮，进了 800 就直线冲」。
- **停止连跳的距离**：`ai_charger3_bhop_min_dist` 六档 170 / 150 / 130 / 115 / 105 / 100，小于该值退出 APPROACH 进 BAIT，也就是不再连跳。这里要注意 `CHARGE_GUARANTEED_MAX_DIST`（110）已经封住了保命中下限，调大它**不会**让牛在 170 距离开冲，只会让最后 60 单位改用 220 跑速走完——玩家因此拿到一段看得见的助跑时间，而不是被一跳怼脸。
- **无视野连跳**：`ai_charger3_bhop_no_vision` 六档 0 / 1 / 1 / 1 / 1 / 1，`ai_charger3_bhop_nvis_maxang` 六档 35 / 35 / 50 / 65 / 80 / 90。简单档要求牛先看见目标才能起跳提速；无视野时 `executeGroundBhop` 直接返回，回退到原生地面移动，不会卡状态机。去掉的是「从看不见的拐角后面用 400 速突然窜出来」，牛的爆发现在是被看见之后才开始的。
- **空中转向**：`ai_charger3_airvec_modify_min_deg` / `max_deg` 六档 65~70 / 60~74 / 55~78 / 50~83 / 47~89 / 45~89 度。方向修正只在这个角度带内生效，抬高 min = 小幅走位它不跟，压低 max = 偏差太大直接放弃。简单档只剩 65~70 度这条很窄的带，等于起跳之后基本按原方向飞完，落点更容易被走位躲掉。侧向连跳回归路径用的是 `AIR_CORRECTION_MIN_TARGET_DEG`（1.0）而不是这个 min，S 形曲线本身不受影响。
- **速度轴顺手再收一档**：`ai_ChagrerBhopSpeed` 30/40/50/60/80 → 20/30/42/55/70，`ai_charger3_bhop_max_speed` 400/400/400/500/700 → 330/360/390/450/600，`ai_charger3_bhop_first_hop_ratio` 0.2/0.3/0.4/0.5/0.6 → 0.0/0.15/0.3/0.45/0.55。简单档第一跳给 0 表示从跑动直接起跳只改方向不加速。音理档三项均不变。
- **没有动的**：`ai_charger3_bhop_before_charge`（冲锋前最后一跳）全档保持 1。关掉之后 CHARGING 在 (commitDist, bhopMinDist + 50] 的容差带里会退回 APPROACH，有 APPROACH ↔ CHARGING 反复横跳的观感风险，而收益只是开冲距离从约 150 压到约 110，不值。想再削一档可以先拿它试。
- 无需重新编译。

### 2026年9月9日 zonemod_anne 去掉会挡特感的新增 stripper 实体

- zonemod 上游用 stripper `add:` 补 clip、blocker、实心模型和梯子。Anne 没有跟着改对应 nav，特感仍按旧网格走，会撞上这些新实体卡住。
- 只动三方图：从 `cfg/stripper/zonemod_anne` 去掉这些图上 2026 年 5 月同步 zonemod 之后新加的梯子/实心模型等会挡特感的几何，包括 City 17、No Echo m3、Carried Off、Dark Carnival Remix、Parish Overgrowth 等。官图 `c1`–`c14` 的 nav 已经过完，stripper 几何 `add:` 全部还原，不改。`env_physics_blocker` 和 `env_player_blocker` 都保留，并把 `BlockType` 改成只挡生还（`1`）。
- 三方图仍保留 filter/modify、道具/药包 `add:`、`nav_fixes` 的 logic_auto，以及更早已经在 anne 里的 clip。以后同步三方图时，没有对应 nav 就不要再复制梯子/实心模型这类会挡特感的 `add:`。

### 2026年9月15日 Spitter 落地补吐（ai_spitter_3 3.0.11）

- **现象**：简单～专家四档的 AI Spitter 几乎吐不出痰，看起来像不会用技能。
- **根因**：`ai_spitter3_air_spit` 为 0 时，空中的 `IN_ATTACK` 是直接丢弃（不排队也不延后），能吐的只有 `FL_ONGROUND` 那一帧；而插件自己在 `ai_SpitterBhopStartDistance`（Anne 三套配置里是 2500）以内每次落地立刻再起跳，`z_spit_range` 远小于这个值，吐痰射程整个包在连跳半径里面。一跳滞空 `sqrt(2 × 56 / sv_gravity) × 2`，`TickrateFixes` 把 `sv_gravity` 锁在 750，约 0.77 秒；100 tick 下就是 77 帧滞空 + 1 帧落地，地面帧占比约 1/78。等于 98% 以上的帧攻击键被清掉，剩下不到 2% 还得正好撞上 AI 的出手时机。极限/音理档没这个问题，是因为空吐开着，走的是 `buttons |= IN_JUMP` 的跳吐分支，根本不判断地面。
- **落地补吐**：空中被清掉的那一口记下时间（`SPIT_OWE_TTL` 1 秒，比一跳滞空稍长，只认当前这一跳欠下的），落地第一帧如果还看得见目标、技能也还能放，就由插件补按攻击并跳过这一帧的起跳。只停这一帧，下一帧照常连跳——离落地才 1 tick，仍在 0.15 秒的落地推力窗口内，连跳链不断、推力照拿满。补按用的是 AI 自己的视角：函数开头 `if (buttons & (IN_ATTACK | IN_ATTACK2)) AIPathMovement_Reset(spitter);` 已经关掉了这一跳的路径修正，`AlignFacing` 不会再改朝向，插件只替它按键、不替它瞄。
- **吐完立刻恢复连跳**：地面那条攻击分支原来只要 `IN_ATTACK` 按着就抹掉 `IN_JUMP`，AI 按住不放时 Spitter 会一直黏在地上。现在用 `spitReadyToFire()`（`m_nextActivationTimer` 的时间戳已过）做条件：只有痰还没放出去时才压住起跳，已经进前摇或冷却就不再理会按键，照常连跳。
- 不加 cvar、不分档：这是修 bug，不是削弱。极限与音理档 `ai_spitter3_air_spit` 为 1，走原来的跳吐分支，行为不变。
- 重新编译：`ai_spitter_3.smx`。

### 2026年9月15日 AI 行为审核修复

- Spitter 的补吐记录在首次落地时立即消费；失去视野、技能未就绪或进入其他提前返回分支时直接丢弃，不再跨到下一跳自动吐痰。
- Tank 的路径前瞻探测改为每只每 tick 独立最多 3 次，并沿路径从近到远检查；遇到遮挡或预算耗尽时保留已确认可达的点，避免远处弯道或其他 Tank 耗尽预算后丢失连跳路径。
- 重新编译：`ai_spitter_3.smx`、`ai_tank3.smx`。

### 2026年9月15日 Tank 空中跟随与左右连跳（ai_tank3 2.1.0）

- 空中每 0.05 秒刷新安全路径前瞻，飞过旧点后继续跟随下一段；追人修正门槛六档降为 10 / 8 / 6 / 5 / 4 / 3°，路径跟随从 1° 开始，保留平滑转向与 89° 上限。
- 恢复原生左右按键的侧向推力；新增距离目标 600 以外的主动左右连跳，六档偏角为 8 / 10 / 12 / 15 / 18 / 20°，首跳随机方向，确认落地后逐跳换边。偏角设为 0 可关闭。
- 侧跳仅用于可视、同层、路径支持的安全直追；近身、拐弯或侧路受阻时回到正常追踪。转向前按脚下地面和剩余滞空时间，用实际碰撞体分段检查抛物线上的墙体/顶棚，并检查断层及特殊路径段，保留梯子让行、速度上限与落地加速规则。
- 重新编译 `ai_tank3.smx`；增加移动逻辑回归检查，覆盖小角度横移、路径续接、侧向受阻回退、左右交替与地形拒绝。

### 2026年9月16日 Tank 安全下落连续跳跃

- 路径明确且落差不超过 256 单位的普通下落，安全检查通过后不再提前减速停跳，改为保速跃出、惯性下落、落地立即续跳并获得完整连跳推力。
- 按实际落差计算更长的滞空时间，检查全程墙体/顶棚和落点四角支撑；边沿不主动蛇形或跳砖，更深落差、梯子、跳跃间隙及不安全路线仍保留限制。
- 更新 3D 对比演示，保留 2.0 的提前减速处理；移动回归检查通过，重新编译 `ai_tank3.smx`。

### 2026年9月16日 Tank 石头出手保护（l4d_rock_lagcomp 2.1-anne）

- 石头实际出手后的无敌时间按简单 / 普通 / 困难 / 专家 / 极限 / 音理六档设为 0 / 0.05 / 0.10 / 0.15 / 0.20 / 0.25 秒，随动态难度配置应用；保护针对石头实体，AI 与玩家 Tank 通用。
- 新增 `sm_rock_release_godframes`（默认 `0.15`，设为 `0` 恢复出手即能打碎）。原 `sm_rock_godframes 1.7` 仍只负责出手回调缺失时从实体生成开始计时的兜底，两个计时独立；半透明提示与实际保护同步。
- 计时边界回归检查通过；重新编译 Anne 版 `l4d_rock_lagcomp.smx`。

### 2026年9月17日 Charger 主动破门（ai_charger3 1.0.1.16）

- 修复普通门挡住目标视野后，Charger 贴门卡住、不主动挥拳的问题。地面低速受阻时，在爪击射程内沿移动方向检测普通门，并优先用正常挥拳破门。
- 保留墙体、玩家及其他实体的遮挡；跳过安全门、不可破坏门，以及空中、梯子、硬直、冲锋和控人状态。
- 增加破门行为回归检查；重新编译 `ai_charger3.smx`。

### 2026年9月17日 Tank 追人转向门槛恢复

- 将 `ai_tank3_airvec_modify_degree` 六档恢复为 60 / 55 / 50 / 45 / 45 / 45°，`ai_tank3_airvec_modify_degree_max` 全档恢复 135°；插件默认值恢复 45° / 135°。
- 实际允许的方向偏差仍由共享移动代码限制在 89°以内；保留从 1° 开始的路径跟随、空中路径续接、左右连跳、安全下落和石头保护分档。
- 同步 3D 演示和参数说明，重新编译 `ai_tank3.smx`。

### 2026年9月19日 修复 Hunter 空中凭空转向

- 修复 Hunter 在飞扑途中可以反复重新起扑、凭空改变方向的问题。高难度档把 `z_lunge_interval`、`z_lunge_cooldown`、`z_pounce_crouch_delay` 归零并启用 `l4d2_hunter_patch_crouch_pounce 2` 之后，AI 会在空中逐 tick 重新起扑，引擎用新向量覆盖当前速度。现在 `ai_hunter_2` 和 `ai_hunter_new` 在飞扑途中都会屏蔽攻击键。
- `ai_hunter_2` 的 `angleLunge()` 按“当前位置 → 目标当前位置”整条重算飞扑向量，一旦在空中被触发就会让 Hunter 重新瞄准并拿到一条满速新向量。现在只有刚从地面起扑（离地 0.25 秒以内）才允许改写 `m_queuedLunge`，`ai_hunter_new` 同样处理。
- 修复 `ai_hunter_2` 算出 `ignoreCrouch` 却从未使用的问题：`l4d2_hunter_patch_crouch_pounce 2` 时 Hunter 不会下蹲，原本会让无视野起扑排队和飞扑前挠人完全不触发。
- 重新编译 `ai_hunter_2.smx` 和 `ai_hunter_new.smx`。

### 2026年9月19日 修复 1vht 命中率统计时有时无

- `1v1_skeetstats` 的开火计数依赖 `player_left_start_area` 事件置位的 `bPlayerLeftStartArea`，而每次 `round_start` 都会把它清零。该事件漏发、或者出安全屋之后再来一次 `round_start`，整局的开火数就一直是 0，准确度那一行只输出"没开枪"，而不受这个门禁限制的击杀数、空爆数却照常显示。现在改用 left4dhooks 的 `L4D_HasAnySurvivorLeftSafeArea()` 直接问 director，并补上 `L4D_OnFirstSurvivorLeftSafeArea_Post`。
- 修复命中率可能超过 100% 的问题：`player_hurt` 里的命中不受上述门禁限制，`weapon_fire` 里的开火却受限制。现在两边用同一个条件。
- `iClientPlaying` 原来只在 `round_start` 和 `player_left_start_area` 赋值，中途接手生还者位置的玩家不会被统计，`GetCurrentSurvivor()` 还可能选到占位的 bot。现在按需重新解析并跳过 bot。
- 1vht 跑在 versus 下且 `versus_round_restarttimer 2`，`round_start` 会赶在延迟 3 秒的报告之前清空所有计数器，导致整段统计打印成 0 或者干脆不打印。现在在 `round_end` 先把数据快照下来再打印，延迟同时缩短到 2 秒。
- 重新编译 `1v1_skeetstats.smx`。

### 2026年9月19日 修复跳舞时有人开安全门导致卡死

- 修复跳舞期间别人离开安全区/打开安全门后，跳舞的人回不了正常状态、开不了枪也做不了任何操作的问题。跳舞开始时 `fornite_l4d` 会把 `m_hActiveWeapon` 置为 -1 并记下原武器实体，而 `l4d2_med_dynamic` 在 `player_left_start_area` 时会给每个生还者删掉旧医疗包再发新的。被删掉的正好是跳舞者藏起来的那把时，`WeaponUnblock()` 的实体引用已失效，判断直接跳过，`m_hActiveWeapon` 就永远停在 -1。
- `fornite_l4d` 现在用 `EventHookMode_Pre` 挂 `player_left_start_area` 和 `door_open`（仅安全门），抢在发放物品的 Post 处理之前让所有人结束跳舞。
- 跳舞开始时除了武器实体，还记下它所在的槽位。`WeaponUnblock()` 的兜底顺序改为：原武器实体 → 原槽位上现在的武器 → 身上任意一把（只在手上确实空着时），这样拿医疗包跳舞的人恢复后手上还是医疗包，不会被切成主武器。恢复时一并清掉 `m_flNextAttack` / `m_flNextPrimaryAttack` / `m_bInReload`，避免直接改写 `m_hActiveWeapon` 后仍然打不出子弹。
- `StopEmote()` 原来只在舞蹈实体仍然有效时才恢复视角、武器和 `MOVETYPE_WALK`，实体先一步消失就只清标志位不恢复状态；`TerminateEmote()`（`round_start`、进服、断线都会走）则完全没有恢复移动方式。两者现在统一调用新增的 `RestoreEmoteState()`，无论舞蹈实体在不在都会解除父实体、复原视角、武器和移动方式。
- 增加兜底自愈：`OnPlayerRunCmd` 发现玩家已经不在跳舞但状态没还原时立即补恢复，卡住的玩家不需要等到死亡或换关。
- 重新编译 `fornite_l4d.smx`。

### 2026年9月22日 Tank 换目标放宽、被喷降权、通背拳不补刀倒地（ai_tank3 2.2.0）

- 修复 Tank 经常死追一个人、很难换目标的问题。原因叠了三层：一是寻路估距只在游戏调用 `ChooseVictim` 时顺带刷新、每次只刷一个人，走近的生还者还顶着之前更远的估距；二是估距直接取命中档的上限，1.15 倍档和 1.5 倍档之间一跳就差 30%；三是为了压住这些噪声，换目标门槛定得很高（得分低 25% 且至少低 150、间隔 2 秒），生还者挤在一两百单位内时基本换不动。
- 估距改为在 `OnPlayerRunCmd` 里独立刷新：每只 Tank 每 0.5 秒轮到每个生还者一次（走不到的 1 秒），全插件每 tick 最多算一个人；命中分档后在“上一档走不通、这一档走得通”的区间里再二分到 64 单位以内取中点。得分 = 当前直线距离 × 绕路系数，两次刷新之间跟着实际距离实时变化。
- 同一层换目标改为：新目标得分 ≤ 当前 × 0.85（`ai_tank3_target_switch_ratio`），且至少低 75（新增 `ai_tank3_target_switch_gain`），距上次换目标 1 秒（`ai_tank3_target_commit_time`）；新目标得分不到当前一半时不等这 1 秒（新增 `ai_tank3_target_decisive_ratio`，0 关闭）。75 大于两人估距误差之和的上限 64，估距噪声不会自己触发换目标；梯子窗口和爬梯期间照旧冻结。
- 被 Boomer 喷到的生还者，选目标得分倍率从 1.25 提到 2.0。同样的寻路距离下 Tank 会绕开被喷的人，只有附近实在没有别人时才追。
- 说明一下口径差异：`l4d_target_override` 的 Tank 条目是 `order 1,2` 加 `voms2 0`，被喷的人在候选阶段就被整个挡掉，order 2 其实永远匹配不到；插件这边保留为软性降权，避免身边只剩被喷的人时 Tank 站着发呆。
- `docs/ai_tank3_scenarios_2026-09-14.html` 不再标注为历史对照：“高台上的人 vs 地面上的人”情景和选目标计算器改按 2.2.0 的规则计算（估距二分、被喷 ×2，四个换目标 cvar 可以在页面上直接改），其余情景仍按 2.0 的判定绘制，“同一层空地追人”“前方是高台边沿”两张补注了 2.1 的变化；同时修正 1.x 对照里被喷生还者的描述（`voms2 0` 在候选阶段就把人挡掉，轮不到 order 2）。当前参数见 `docs/annehappy_dynamic_ai_difficulty.md`。
- 通背拳不再给倒地/挂边的人补刀：范围内还有人站着时，额外的 `SweepFist` 只扫站着的，周围全倒了才照常扫。原来这段循环只判断“活着、看得见、128 以内”，Tank 站定打一个人时，脚边倒地的队友每一拳都要白挨一次，几拳就被打死（1.x 同一段循环也是这样）。
- 重新编译 `ai_tank3.smx`。

### 2026年9月22日 所有档位禁止 Smoker 在梯子上拉人

- 修复 Neri 档 Smoker 可以在梯子上吐舌拉人、拉住后还一边拖人一边继续往上爬的问题。Neri 开启的 `l4d_air_abilities_patch_neri` 为了让 Smoker 能在空中吐舌、空中拉人，去掉了原版舌头两处“必须站在地面”的判断：`CTongue::IsAbilityReadyToFire` 的吐舌条件，以及 `CTongue::OnUpdateAttachedToTargetState` 里“离地就断舌”的处理。爬梯子同样不算站在地面，所以 Smoker 在梯子上也能吐舌，拉住之后舌头也不会断。原版拉人时靠 `GetRunTopSpeed` 把 Smoker 的移动速度压到 1 来定身，但爬梯用的是固定爬梯速度，不受这个限制，AI 的爬梯动作就接着执行，把人一路往上拖；`l4d2_ai_ladder_boost` 的爬梯加速又把这个速度放大了几倍。
- 空拉是空拉，不是梯子拉：`l4d_air_abilities_patch` 现在不分档位、也不看 Neri 补丁是否开启，只要 Smoker 处于爬梯状态，舌头一律视为未就绪，AI 和真人都吐不出舌头；已经拉住人的 Smoker 一旦进入爬梯状态就立即松舌（走原版断舌同一个 `ReleaseTongueVictim` 流程，照常进入冷却）。原版虽然要求站在地面才能出舌，但刚攀上梯子底部、脚还贴着地面时仍算落地，这种情况现在也一并禁止。Neri 档的空中吐舌、空中拉人不受影响。
- 拉人期间真正定身：原版所谓“拉住人不能动”，只是舌头伸出期间把 Smoker 的跑速上限压到 1、再去掉跳和蹲（`CTerrorGameMovement::CheckParameters`），前进键和移动输入都还在。上梯子只看有没有朝梯子方向的移动输入、离梯子是否在 2 个单位以内，所以 AI 走到梯子底下正要爬时在地面拉到人，寻路还在往梯子里顶，就会直接挂上梯子，按固定爬梯速度往上爬（原版会因为离地断舌，Neri 档则一路拖着人爬）。现在从舌头伸出到收回（`m_tongueState` 非 0，和原版定身用的是同一个判定），所有 Smoker 的移动键和移动输入都会被清掉，真正一动不动，根本挂不上梯子，这一口也不会因为强制松舌白白浪费；“拉着人上了梯子就松舌”保留作兜底。`ai_smoker3` 在这段时间里也不再连跳、不做空中速度修正，因为这两样是直接改速度，会绕开定身。
- `ai_smoker3_jump_pull` 原来用“没有落地实体”来判断是否在空中，梯子上同样满足，AI 会在梯子上一直按吐舌键。现在排除爬梯状态。
- `l4d2_air_data.txt` 新增 `CTongue::IsAbilityReadyToFire` 的 DHooks 函数定义；重新编译 `l4d_air_abilities_patch.smx` 和 `ai_smoker3.smx`（1.0.1.5）。

### 2026年9月23日 Charger 连跳空中转向收紧（ai_charger3 1.0.1.18）

- **空中转向预算**：新增 `ai_charger3_air_turn_budget`。牛每次离地时记下起跳方向，这一跳在空中最多只能偏离这个方向这么多度，用完就按惯性落地。接近阶段的空中修正和冲锋前的空中追踪共用这一份预算。原来冲锋前那一跳在空中每 0.05 秒朝你的预测位置修正一次，最小阈值只有 1 度，看到牛起跳再横移基本躲不掉；现在横移出预算就能让它扑空。六档为 12 / 16 / 20 / 30 / 40 / 45 度，侧向连跳（S 形蛇皮）的摆幅也被这个预算封顶。
- **转得越多，加速越少**：每次起跳的连跳加速度按 `加速度 × (1 − θ / 90)` 折算，θ 超过 90 按 90 算（不加速）。θ 是起跳改向角，也就是起跳前在地面的速度方向和这一跳方向的夹角；如果是落地后紧接着的那一跳，再加上上一跳在空中偏离起跳方向的最大角度。边蛇皮边追踪边加速、落地瞬间急转弯都不再是免费的。近战博弈里的后跳基本是掉头，折算后大多只剩跑速。
- **冲锋前最后一跳**：原先直接加满额连跳加速度，从跑动中起跳也能白拿一整份；现在和其他连跳同一套规则（第一跳按 `ai_charger3_bhop_first_hop_ratio` 折算，再按转角折算）。一跳够到冲锋距离的情况变少，更多时候要多跑一段。
- **高档位速度上限**：`ai_charger3_bhop_max_speed` 极限档（level5）600 → 500，音理档（level6）700 → 600。
- 调试日志：Path / Direct 起跳日志里的 landing hop 以前恒为 0（在消费落地标记之后才读取），已修正；四种起跳的日志都会打印这一跳计入的转角和加速度折算系数。
- 重新编译 `ai_charger3.smx`。

### 2026年9月23日 药役刷药位置控制（confoglcompmod ItemTracking）

- 普通 / 硬核 / 喷子药役（以及共用普通药役配置的 WitchParty、牛牛冲刺）现在只在地图进度 30%–90% 之间刷药：`confogl_pills_flow_min 0.3`、`confogl_pills_flow_max 0.9`。这是上游 ItemTracking 已有的进度窗口，之前药役没有打开。药的数量仍按 `confogl_pills_limit` / mapinfo 的 `pain_pills`，在 30%–90% 之间按进度均匀挑选。
- 新增 `confogl_pills_flow_max_detour`（药役设为 300）：药只保留在起点到终点的主路线上。插件先量出起点到终点安全屋的最短可走路线长度，再检查每瓶药绕去拿它要多走多少：走在主路上顺手就能拿到的药绕路接近 0，深度为 d 的侧屋、死胡同或岔路里的药绕路约为 d，超过 300 的删除。这一步在药间距和数量筛选之前执行，所以留下的药都从主路上的点位里挑。
- 新增 `confogl_pills_flow_fill`（药役设为 1）：筛完后药数不够上限时，不拿侧屋里的药凑数，而是在进度 40%–80% 的主路线上补刷（`confogl_pills_flow_fill_min 0.4`、`confogl_pills_flow_fill_max 0.8`，并且不会超出上面的 30%–90%）。缺几瓶就把 40%–80% 等分成几段，每段随机取一个进度，在离这个进度最近的主路线导航区（带 ESCAPE_ROUTE 标记，排除出生点、安全屋和救援区域）里随机找落点：要有地面、放得下、离其他药至少 128 单位，并且不在 mapinfo 标出的起点 / 终点安全屋范围内。每个进度最多试 32 个导航区，还不够就在 40%–80% 里再随机试几次。原图一瓶药都没有也会补。这一步不寻路。补刷的药会记进 ItemTracking，团灭重开后位置不变；没补满时日志里会记下补了几瓶。
- 药的光束调明显：`data/l4d_random_beam_item.cfg` 里止痛药的光束从白色、高 20 改为绿色、高 250、宽 15，并打开底部光晕（光晕可以透墙看到）。这个文件 Anne 战役、绝境也在用，那边的药光束也一起变了。
- 新增 `anne_pill_hint.smx`（普通 / 硬核 / 喷子药役、WitchParty、牛牛冲刺加载）：第一个生还者出安全屋时，在聊天栏告诉所有人这一关路上一共几瓶药、分别在多少进度，例如“38%、52%×2、71%”。安全屋里的药不算；进度用药所在导航区的进度值，和删药时的算法一致。提示支持简体中文、繁体中文、英语、日语、韩语。
- 个别地图可以在 mapinfo 里用 `pillflow_min`、`pillflow_max`、`pillflow_max_detour`、`pillflow_fill`、`pillflow_fill_min`、`pillflow_fill_max` 单独调整；`confogl_pills_flow_visualize 1` 不删药，只用发光标出结果（白色 = 保留，绿色 = 补刷，红色 = 进度窗口外，品红 = 不在主路上，橙色 = 离上一瓶太近，青色 = 超出数量）。救援关默认不做这些筛选（`confogl_pills_flow_finale 0`）。
- 重新编译 `confoglcompmod.smx`，新编译 `anne_pill_hint.smx`。

### 2026年9月23日 Tank 目标跑到身后改为掉头跳（ai_tank3 2.3.0）

- **问题**：直追时被人从身边闪过，或者换成了身后的目标，Tank 的速度方向和目标方向夹角一超过 89°，空中修正就不再转向（共享移动代码的上限）。落地时又按 1.x 的叠加规则起跳：原来的速度全部保留，只朝目标加一份推力，所以还是顺着原方向跳，每跳只慢几十。看起来就是盯着人连续往后跳好几跳，要等速度掉到 200 以下或者前面撞墙才停下来掉头。
- **空中刹车**：直追起的这一跳，要去的方向一落到身后，就按 `ai_tank3_bhop_reverse_brake`（默认 1500 单位/秒²）把水平速度刹到跑速，只减速不改方向。刹车前会按刹车后的速度重查剩余路线，落点不安全（断层、坑边）就不刹。
- **落地掉头跳**：落地时目标仍在身后 89° 以外，`ai_tank3_bhop_reverse_hop`（默认 1）会改成掉头跳：直接对准目标、按跑速起跳，这一跳不给加速度，也不左右侧跳。连跳不中断，但攒下的速度清零，之后照常逐跳加速。被闪过的代价从“往回跑出去好几秒”变成“丢掉攒下的连跳速度”。
- 往回跳只剩当前这一跳没飞完的部分（一跳最长约 0.77 秒），不会再连续往后跳。目标在身前 89° 以内的直追（包括左右连跳和 45°～60° 的修正门槛）、沿路径连跳都不变。
- 两项不参与动态难度分档；设 `ai_tank3_bhop_reverse_hop 0`、`ai_tank3_bhop_reverse_brake 0` 可恢复旧行为。`ai_tank3_log_level 2` 时控制台会打印 `reverse hop` 日志，方便实测。
- 同步 `docs/annehappy_dynamic_ai_difficulty.md` 和 Tank 情景图鉴（`docs/ai_tank3_scenarios_2026-09-14.html`），重新编译 `ai_tank3.smx`。

### 2026年9月25日 物品光束改为玩家可自定义（l4d_random_beam_item 1.1.0）

- **标准光束**：`data/l4d_random_beam_item.cfg` 原来的 `default` 段改为 `standard`（标准光束：长 100、宽 6、HDR 2.0、白色、无光晕），每个物品只写和标准不同的部分；所有物品改为固定的类别颜色，不再随机。这个文件现在只是服务器默认：默认显示的仍然只有止痛药（绿色、长 250、宽 15、带光晕）和侏儒（白色、长 30、宽 5），和之前一样。
- **物品分组**：物品按 14 组归类（止痛药、肾上腺素、医疗包、电击器、投掷物、升级弹药包、T1 武器、T2 武器、特殊武器、手枪、近战、弹药堆和升级、可搬运物品、其他），分组和菜单顺序在数据文件的 `group` / `groups` 里配置。
- **玩家设置**：输入 `!beam` 打开菜单，只改变自己看到的效果：
  - **全部物品**：显示（默认 / 全部隐藏）、长度、宽度（标准的 50%–300%）、颜色（9 种）、光晕（开 / 关）。
  - **按物品设置**：每组单独设置显示（显示 / 隐藏）、长度、宽度、颜色、光晕；没设置的项跟随「全部物品」，单独设置过的组在菜单里标 [自定义]。
  - **快捷样式**：明显（长宽 150%、开光晕）、简洁（长 50%、宽 75%、关光晕）、全部关闭、默认；只改「全部物品」，倍率可在数据文件 `styles` 段调整。也可以直接输入 `!beam bright/subtle/off/default`，`!beam reset` 全部恢复默认。
- **默认不显示的物品也能打开**：比如有人把「肾上腺素」设为显示，服务器就给肾上腺素建光束，但只对选了显示的玩家打开，其他人看不到；没有玩家需要时这些光束会删除。服务器实体数达到 `l4d_random_beam_item_player_edict_limit`（默认 1900）后不再新建这类光束，并提示玩家；设为 0 可以关掉这个功能。所有物品的光束都会动态生成（物理道具 `prop_physics` 除外，它的数量太多）。
- **MySQL 保存**：玩家设置存到 databases.cfg 的 `rpg` 库，新表 `beam_item_prefs`（按 Steam2 ID），插件启动时自动建表，`database.sql` 同步加入。进服时读取，改设置后 3 秒写入，离开服务器时再补存一次。数据库不可用时设置只在本次连接有效，并提示玩家。
- 实现：用 SendProxy 扩展（`sendproxy2`）按玩家改写每条光束下发的开关、长度、宽度、颜色和光晕，服务器上的光束本身不变；客户端只在创建光束时读取颜色和光晕，所以改设置后会对这个玩家先关掉光束 0.3 秒再打开。只有和服务器值不同的属性才会改写，默认设置的玩家不增加额外的打包开销。服务器没加载 SendProxy 扩展时，所有人按数据文件显示，`!beam` 提示暂不可用。
- `sm_beamreload` 重新加载数据文件时，在线玩家的设置按分组名保留。
- 聊天提示和菜单支持简体中文、繁体中文、英语、日语、韩语、越南语。
- `docs/plugin_commands.md` 补上 `sm_beam`；重新编译 `l4d_random_beam_item.smx`。

### 2026年9月25日 数据库连接收敛：新增 anne_db 连接中心

- 新增 `extend/anne_db.smx`，在 `cfg/generalfixes.cfg` 第一行加载。同一个数据库只保留一条共享 MySQL 连接，各插件拿到的是这条连接的副本。每台服的数据库连接从最多约 22 条降到 3 条（Anne 模式 5 条）。SourceMod 的线程查询本来就在同一个数据库线程里排队，共享连接不影响速度。
- 已接入：l4d_stats、rpg、l4d2_hitsound、l4d2_damage_show、l4d2_scripted_hud、l4d2_blacklist、global_chat、chatlog、lilac、l4d_player_count_unload_mode、l4d_random_beam_item、annehappy_dynamic_ai_difficulty、anne_traitor_quota、spawn_vote_menu、sbpp_main、sbpp_comms、sbpp_checker、sbpp_sleuth。没有加载 anne_db 时，各插件自动回到原来的独立连接。
- 数据库断网时不再卡服：连接失败后 30 秒内直接返回，不在主线程反复等待；游戏过程中的按需重连不再阻塞主线程。`databases.cfg` 里 MySQL 的连接超时从默认 60 秒改为 15 秒。
- 连接中心每 120 秒保活一次（MySQL `wait_timeout` 为 600 秒），空闲后的第一条查询不会再失败。插件各自的保活和每张图断开重连已去掉。
- 修复：l4d_player_count_unload_mode 多个 cvar 连续变化时会泄漏数据库连接；l4d_stats 清空统计改用 SourceMod 事务，不会再把其他插件的查询卷进同一个事务；l4d_stats 读取影响行数时的竞态。
- 新增管理员控制台命令 `sm_annedb_status`，查看各数据库连接状态。
- 数据库插件的写法要求已写入 `AGENTS.md`。

### 2026年9月26日 止痛药光束调小

- `data/l4d_random_beam_item.cfg` 里止痛药光束的高度从 250 改为 100，宽度从 15 改为 10；颜色（绿色）、HDR 亮度和透墙光晕不变。这是服务器默认值，玩家用 `!beam` 调过长度、宽度的，按新的默认值换算百分比。

### 2026年9月26日 RPG 菜单加入物品光束设置

- `!rpg` / `!buy` 主菜单在「命中反馈菜单」后面新增「物品光束设置」，点进去就是 `!beam` 的光束设置菜单。只在加载了 `l4d_random_beam_item` 的模式里显示（该插件现在注册了同名库，`rpg.smx` 用它判断）。
- 重新编译 `rpg.smx` 和 `l4d_random_beam_item.smx`。

### 2026年10月1日 网络质量提示：choke 漏检、丢包方向修复

- `network_quality_hint` 升级到 1.1.7。引擎给出的 loss/choke 只是最近约 1 秒的滑动平均，旧版每 5 秒才读一次，等于随机抽一秒；尸潮、大量实体时那种一两秒的 choke 基本抽不中，聊天提醒还要求连续 3 次超标，所以 choke 几乎从不触发。
- 现在每秒探测一次，每个检测周期（`nqh_check_interval`，默认 5 秒）按窗口平均值判断 ping/loss/choke；超时只要窗口内出现过就算。阈值不变：聊天提醒 choke 5%，网站异常事件 choke 20%。
- 上报网站的 avg/p95 用每个窗口的平均值，max 用窗口内最高的一秒，短时尖峰不会再漏掉。
- 丢包改为统计玩家发给服务器的方向（和 `status` 里的 loss 是同一个数）。服务器不知道自己发出去的包丢没丢，旧版统计的「服务器发给玩家」方向丢包恒为 0，所以丢包提醒和网站异常从来没触发过。
- 新增 `nqh_report_loss_limit`（默认 5%）：窗口平均丢包高于它才记网站异常事件；聊天提醒仍用 `nqh_loss_limit`（2%，连续 3 个窗口）。
- `!net` 的检测口径说明补上丢包方向；提醒里的异常原因和「[网络]」标签改走翻译文件，六种语言都会按玩家语言显示。
- 重新编译 `network_quality_hint.smx`。网站后台对应改动见 NewAnneWeb：丢包列改显示玩家发给服务器方向，连接异常记录显示原因（loss / ping / choke / timing_out）。

### 2026年10月3日 纯战役地图对抗机关兼容

- 新增 `l4d2_coop_versus_compat.smx`，在地图载入前将纯战役三方地图 `info_gamemode` 的 `OnCoop` / `OnCoopPostIO` 连接改接到对应的对抗输出，保留参数、延迟与触发次数；不伪造游戏模式或触发全局 `OnCoop`。
- 默认自动识别缺少原生 versus 声明的 coop 地图，保护官方图及原生对抗图；支持 `configs/l4d2_coop_versus_compat.cfg` 逐图启用或排除，控制台 `sm_coop_versus_status` 查看结果。加载插件或更改配置后需重新载图。
- 地图投票升级到 `0.9.3-custom`，战役章节补入对抗的默认范围扩大到所有配置（`l4d2_mapvote_versus_from_coop 2`）。兼容插件不修复 NAV、脚本内模式判断或自定义救援，具体地图仍需验证换边、切关和结算。
- 增加仅服务器控制台使用的 `sm_mapvote_list`，直接读取玩家菜单构造出的三方战役条目。云35实测 Utopia：versus 下关闭注入时不显示，开启后显示，三章均可载入并正确识别章节及终局；真人交互、自然换边和救援结算未验证。另确认服务端 VPK 文件名中扩展名前的小数点会导致该服引擎漏挂载，临时无额外小数点软链接可解决挂载。测试后已恢复服务器，详情见 `docs/coop_versus_cloud35_test_2026-10-03.md`。

### 2026年10月3日 战役图转对抗的 Boomer 模型初始化修复

- 地图投票升级到 `0.9.4-custom`，在 `OnMapInit` 重新注入 versus 任务信息，并清除上一张图的注入缓存。修复 Utopia 首章初始化模型时任务查询为空、Boomer 列表缺项导致的生成崩溃，保留男、女两种模型。
- 沿用 `l4d2_mapvote_versus_from_coop` 开关；开关需在载图前生效，更新插件后重新载图。无需设置 `no_female_boomers` 或修改 NAV。

### 2026年10月5日 Tank 投石时机与石头保护（ai_tank3 2.3.2 / l4d_rock_lagcomp 2.2-anne）

- 石头保持固定 100 血。离手无敌时间在全档增加 0.1 秒的基础上，非音理五档再增加 0.05 秒，改为 0.15 / 0.20 / 0.25 / 0.30 / 0.35 / 0.35 秒，AI 与玩家 Tank 通用；插件默认值为 0.25 秒，不再叠加额外的血量或距离保护。按前五档出手速度 800、音理 1000 的低仰角近似，无敌期水平位移约为 120 / 160 / 200 / 240 / 280 / 350 单位，实际取决于出手速度和仰角。
- 普通 AI 投石起手范围改为 200～450 单位（含边界），从范围内选择最近的可见有效目标。当前追击目标太远或太近时允许另选投石目标；没有合适候选就不起手。出手时重新选择范围内目标，若已无人符合则保留原生弹道，已起手的石头仍会飞出。反头顶卡、骑头的强制投石保留原规则。普通连跳能力、投石间隔和命中生还伤害未调整。
- 移除投石起手时额外向上加速的跳砖逻辑，并删除 `ai_tank3_jump_rock` 开关及六档配置项。普通连跳保持原规则，仍可能在连跳途中投石；投石动画不再额外触发起跳。
- 石头保护与命中历史使用同一射手时间，回滚改用 outgoing 延迟加插值，并受 `sv_maxunlag` 和有效历史限制；近似准星射线增加遮挡检测，只结算最近一颗石头。
- 默认 `sm_rock_native_shotgun 1` 使用引擎实际霰弹命中伤害，不再把全部弹丸伤害集中在一条准星射线上。霰弹不使用本插件的位置回滚；设为 0 可回退旧近似。
- 重新编译 `ai_tank3.smx`、`l4d_rock_lagcomp.smx`，同步六档配置和文档；保护边界、回滚历史、霰弹计伤及投石时机回归测试通过。尚未部署实服，实际命中率与高延迟场景待验证。

### 2026年10月12日 Anne 药品管理迁移至 Confogl

- 删除旧 `remove`、`replace` 插件及加载引用，地图药品统一由 Confogl 管理。普通 Anne、牛牛冲刺、女巫派对默认路药上限为 4；Hardcore、Shotgun 保持 2；逐图药量覆盖与 Zonemod 对齐，c1m4 路药为 0、救援桌保留 4 瓶。
- 保留多人模式 30%–90% 的药品进度限制、40%–80% 的补药范围和避门规则；救援关继续豁免进度筛选及补药。Alone 单人和 1vHT 默认路药上限均为 1，救援补给由 Confogl 按单人生还者上限保留 1 瓶，地图覆盖不能提高路药上限。
- 修正 Confogl WeaponInformation 的实体遍历范围，避免实体编号存在空洞时漏扫高编号物品；重新编译 `confoglcompmod.smx`。
- 药品出门提示在救援关计入救援桌的药，仍排除起点补给，避免实际有药却显示“无药”；`anne_pill_hint.smx` 更新至 1.0.4。

### 2026年10月15日 关闭 Hunter / Jockey 空中背身

- 简单、普通、困难、专家、极限、音理六档统一关闭 Hunter 和 Jockey 的空中背身，`ai_hunter_back_vision` / `ai_JockeyBackVision` 均设为 `0`；AnneHappy、Hardcore、Shotgun 三套模式的 Jockey 基础值同步设为 `0`。
- 修正 `ai_hunter_2` 在背身概率为 `0`、随机值恰好也为 `0` 时仍可能触发背身的问题：执行背身前检查当前概率必须大于 `0`。已重新编译 `ai_hunter_2.smx`，六档配置核验与编译通过。

### 2026年10月18日 Anne 武器投票同步 Zonemod 2.9.2b

- 将 Anne 模式投票菜单中的 Zonemod 武器选项从 2.6.4 更新为 2.9.2b，并同步 `cfg/vote/weapon/zonemod.cfg` 的 Uzi、消音 SMG、MP5 和 Magnum 参数。
- AnneHappy / AnneHappyPlus 保留各自 Uzi、消音 SMG 平衡，补入 MP5 的 26 伤害、2000 射程、0.80 衰减、2.35 移动散布、2.7 秒换弹和 60 发弹匣。

### 2026年10月19日 Anne 冲锋枪按距离重新平衡

- 参考 Zonemod 2.9.2b 的分工，将消音 SMG 定位为近距离爆发、MP5 定位为中距离持续射击、Uzi 定位为远距离与精度。按 Uzi / 消音 SMG / MP5 顺序，AnneHappy 单发伤害为 24 / 32 / 31，AnneHappyPlus 为 26 / 35 / 34；两档距离衰减系数统一为 0.83 / 0.65 / 0.80。
- 两档 MP5 的每发散布设为 0.24、移动散布设为 1.8，保留 60 发弹匣、2.7 秒换弹和 2000 射程，使其拥有较长的连续射击窗口，并以较长换弹作为取舍。
- AnneHappyPlus 的 Uzi / 消音 SMG / MP5 对 Tank 伤害倍率分别为 0.91 / 0.92 / 0.91，使三把枪对 Tank 的输出接近各自的普通 AnneHappy 数值。

### 2026年10月24日 同步 upstream/master 至 bb375533f

- 合入 SirPlease/L4D2-Competitive-Rework 自 Zonemod 2.9.2（`8809937d0`）之后的 16 个提交，至 2026-10-23 的 `bb375533f`。
- Left4DHooks 更新到 1.174。`left4dhooks_version` 与 `l4d2_addons_eclipse` 继续使用 `FCVAR_NONE`，不写入 A2S rules；自动更新保持关闭。
- `plugin_manager` 取代 `predictable_unloader`。Anne 各模式的 `confogl_off.cfg` 改为 `pm_unload_plugins refresh`。未加载 `plugin_manager.smx` 时，比赛模式的加载和切换会拒绝执行，并提示玩家。
- 同步上游的近战生成修复、Tank 可砸物高亮重写、ReadyUp 10.2.9、药丸传递重载、弹夹换弹修复、感染者梯子碰撞修复和 fullupdate 修复。Tank 高亮相关 ConVar 仍不进入 A2S rules。Anne 模式中生还者旁观 Tank 时仍会把控制权交还 Bot；冲锋中的 Charger 不会被中途踢出。
- 官方图 c7m3 静态垃圾箱的可见梯子已同步到 `zonemod` 与 `zonemod_anne` stripper。
- 已重新编译 `left4dhooks.smx`、`confoglcompmod.smx`、`playermanagement.smx`、`l4d2_tank_props_glow.smx` 和 `readyup.smx`。

### 2026年10月25日 Anne 默认枪械加入 MP5

- Anne、牛牛冲刺、女巫派对不再把地图上的 MP5 换成消音 SMG。MP5 与 Uzi、消音 SMG 一起作为默认一级冲锋枪保留。Hardcore 仍禁用 MP5，散弹模式仍把三把冲锋枪换成散弹枪。
- 三把冲锋枪的当前平衡候选参数详见 2026年11月8日记录。

### 2026年10月25日 一瓶药只给药分一次

- `l4d_stats` 更新至 1.5.7。止痛药和肾上腺素生成时各得到一个编号。同一回合里，一瓶药第一次成功递给生还者并计分之后，再递给任何人都不计分。
- 回合开始，包括灭团后重开，会清空这份记录，下一回合同一瓶药可以再计一次分。
- 换弹给药若删掉旧实体并新建一瓶，一秒钟内的 `weapon_given` 会让新实体沿用原编号，本回合不能靠换实体再拿一次分。接收者手里对不上这瓶药时不计分，也不会把别的药标成已经给过。
- 每人每回合给药和肾上腺素合计最多 2 次的上限保持不变。已重新编译 `l4d_stats.smx`。

### 2026年10月25日 Anne 换药改为 fix_pill_pass

- AnneHappy、Hardcore、Shotgun、牛牛冲刺、女巫派对、1vHunters、Alone 不再加载 `pill_passer`，改为加载 `fix_pill_pass`，并设置 `fix_pill_pass_reload 1`。按换弹仍然递止痛药和肾上腺素，走游戏原版递药，可以记给药分。
- 这两个插件不再同时加载。

### 2026年10月25日 全部模式换药改为 fix_pill_pass

- 其余仍加载 `pill_passer` 的模式全部改为 `fix_pill_pass`，并设置 `fix_pill_pass_reload 1`。包括战役、写实、突变及其衍生，以及 ZoneRetro、ZoneHunters、Equilibrium、Apex、NeoMod、NextMod、AcemodRv、PMElite、Deadman 和引用这些插件列表的 1v1、2v2、3v3。
- 配置里不再有模式加载 `pill_passer`。按换弹仍递止痛药和肾上腺素，走游戏原版递药。

### 2026年10月26日 Anne 地图生成 MP5 与商店首购免费

- Anne、牛牛冲刺、女巫派对复用 Zonemod 的 `l4d2_allow_cs_weapons`、`l4d2_weapon_spawn_variety` 和 `director_cs_weapon_spawn_chance 1.0`，让已有 Stripper `any_smg` 点及普通固定冲锋枪点随机生成 Uzi、消音 SMG 或 MP5。沿用插件对一级散弹枪点的同类随机化，不覆盖明确指定武器的 `weapon_spawn` 点；Hardcore、纯散弹不接入这两个插件，原有限制不变。
- RPG 商店 MP5 与 Uzi、消音 SMG 使用相同规则：共享一次首购免费资格，之后每次 50B，不再固定收费 100B。菜单同步显示当前价格，成功领取后消耗首购资格；保留商店开关与 15 秒购买冷却，购买提示继续使用现有多语言短语。已重新编译 `extend/rpg.smx`。
- 本次只接通地图生成和商店领取，不修改 AnneHappy / AnneHappyPlus 的伤害、射速、散布、衰减、弹匣或换弹数值，平衡调整留待对比后决定。

### 2026年10月30日 Tank 连跳投票接入动态难度覆盖

- Anne 普通、Hardcore、纯散弹和多人模式的 Tank 连跳开关投票统一调用现有 `vote/tank_bhop_on.cfg` / `vote/tank_bhop_off.cfg`，同时设置连跳开关和动态难度覆盖值，避免关闭后被重新应用的难度档位开启。单人模式已有相同处理，插件逻辑不变。

### 2026年10月31日 刷特 Nav 缓存初始化修复

- 修复 `infected_control.smx` 在 `OnPluginStart` 过早调用 `L4D_GetAllNavAreas`，被新版 Left4DHooks 拒绝并导致插件加载失败的问题。Nav 索引初始化改为复用 `OnMapStart` 后现有的 1 秒建图定时器，移除插件启动时的重复建图调度；不修改刷特波次或倒计时规则。

### 2026年11月5日 修复换图与安全区回调的失效指针

- `l4d2_melee_spawn_control` 更新至 1.4.1：不再跨回调缓存引擎任务数据指针。换图、切换任务或卸载时，按任务名称从当前任务表重新定位近战列表；任务已删除或列表已被刷新、其他插件修改时跳过恢复，避免写入已释放的数据或覆盖新列表。
- `l4d2_door_lock` 更新至 2.13：机器人触发首人离开安全区时，回传起点改为回调结束后延迟执行，避免在 Left4DHooks 前后置回调之间使玩家对象失效。延迟任务按连接序号重新查找机器人，回传后再次核对实体、存活及队伍状态；失效或被替换时跳过后续操作。Left4DHooks 保持原版 1.174。
- 近战生成与门锁插件已重新编译。生产函数体回归覆盖任务表刷新与恢复、机器人延迟回传及失效／复用连接；保留隔离 SRCDS 的任务表测试夹具。

### 2026年11月6日 同步上游修复

- 同步 `upstream/master` 至 `0390482d4`，合入 11 个提交：优化多个 CollisionHook 插件，更新幽灵反作弊，阻止暂停期间按住攻击键实体化特感并屏蔽 `bugpause` 刷屏；观战 HUD 改用武器自身弹药类型读取备弹，修复 MP5 等武器显示。
- 新增语音机制修复，避免语音传输影响感染者叫声和生还者噪音；用 `l4d2_vomit_collision_fix` 替换旧吐汁射线补丁，仅让已经中胆汁且倒地、被 Hunter 扑住或 Charger 压制的生还者使用命中盒检测，避免继续挡住身后目标的吐汁。
- `zonemod_anne` 同步 c7m3 垃圾箱梯子的 `func_brush` 显示修正及 Amid The Ruins 第三关渡船补给阻塞修复。Downpour 第一、四关新增拖车底裙实体碰撞仅保留在 Zonemod，Anne 未配套更新 Nav，因此不复制。
- 保留本地多语言提示、Anne 暂停规则、Tank HUD 定制及 ConVar 可见性策略，重新编译四个合并插件；CI 暂停使用上游已撤下的 SourceMod 1.13.7296 构建，保留 1.12。

### 2026年11月7日 补刷止痛药避开弹药堆

- 修复 Confogl 主路线补药会与 `weapon_ammo_spawn` 弹药堆重合、导致药无法拾取的问题。补药落点现在显式避开弹药堆的水平包围范围，并额外留出 48 单位拾取空间；同时检查高度，避免楼上楼下的弹药堆误挡落点，原有避门和药瓶间距规则保持不变。
- 此前仅有避门处理，空间检测会忽略所有 `weapon_` 实体，尚无弹药堆专用避让。本次补齐检测，保留原有开局 1 秒处理时序。已重新编译 `confoglcompmod.smx`，定向回归覆盖重合、拾取间距、旋转覆盖、楼层分离、多弹药堆和零包围盒。

### 2026年11月7日 补药路线与分布优化试验

- 新补止痛药复用原生药的主路线绕路检查，原图无药时也建立路线；同一补药批次缓存各候选 Nav 的检查结果。开启路线限制但无法建立起终点可走路线时，记录原因并跳过补药。
- 补药把已有药的位置纳入规划，每次优先填补药范围内最大的进度空档，在空档中部随机选目标；成功后用实际落点更新空档，失败则在剩余尝试中探索其他空档。保留原有药量、进度范围、开局时序、避门、避弹药堆及药瓶间距限制。
- 路线绕路量改为使用同一 Nav 距离口径计算“起点到药 + 药到终点 − 起点到终点”，并分别验证生还者可以走通两段；移除 flow 比例换算和重复二分寻路，避免把后半程主路误判为岔路。
- 已重新编译 `confoglcompmod.smx`。在无人云82临时隔离测试3张地图，3次地图筛选及9次清空补药均达到4瓶，保存点位恢复后的数量和位置一致；300单位绕路阈值足够，本轮未放宽至500。完整处理耗时约0.14–1.00秒。测试后已恢复原插件、地图、参数和访问设置，文件哈希及状态核验通过；未推广上线。

### 2026年11月7日 新增弹药网络位宽扩展插件并全模式默认启用

- 新增 `l4d2_ammo_bit_widener_ext`（`addons/sourcemod/plugins/l4d2_ammo_bit_widener_ext.smx`、`addons/sourcemod/scripting/l4d2_ammo_bit_widener_ext.sp`、`addons/sourcemod/scripting/include/sendtable.inc`、`sendtable.ext` 扩展及 `extensions/sendtable/README.md` 源码来源说明），将 `CTerrorPlayer.m_iAmmo` 备弹位宽从 10 位拓宽至 16 位、`CBaseCombatWeapon.m_iClip1` 弹匣位宽从 8 位拓宽至 16 位，让客户端 HUD 正常显示超过 1023 的备弹与超过 255 的弹匣（最高 65535）。
- 在 `cfg/sharedplugins.cfg` 中加入 `sm plugins load l4d2_ammo_bit_widener_ext.smx`，随服务器启动及所有模式默认启用。

### 2026年11月8日 AnneHappyPlus 与普通 Anne 冲锋枪平衡候选（未部署）

- 重设计三把一级冲锋枪的正交定位：`AnneHappyPlus` 下 Uzi / 消音 SMG / MP5 的单发伤害设为 25 / 29 / 33，距离衰减系数设为 0.94 / 0.80 / 0.88，对 Tank 倍率设为 0.91 / 0.87 / 0.88；普通 Anne（`AnneHappy`）同步设为伤害 24 / 27 / 31、衰减系数 0.935 / 0.80 / 0.88、对 Tank 倍率 0.96 / 0.94 / 0.95。
- 细化散布、换弹与穿透分工：Uzi 换弹缩至 1.65s、移动散布降至 1.35°、散布恢复提至 6.0、最大散布降至 20°；消音 SMG 站立 / 蹲姿 / 移动散布设为 1.25° / 0.90° / 2.00°、每发扩散提至 0.38° 并显式将 `gainrange` 归零；MP5 射程设为 2200、弹匣 55 发、换弹 2.60s，站立 / 蹲姿散布压至 0.75° / 0.45°、移动散布设为 2.60°、每发扩散 0.35°、最大散布 25°，并赋予 `penpower` 40 与 `charpenmaxdist` 300。
- 按全部命中计算，`AnneHappyPlus` 在 100u 三人最优冲锋枪对 Tank 集火约为 1158 DPS（旧版基线约 1151 DPS）；仅更新本地配置与 NewAnneWeb 未发布对比快照，尚未部署游戏服。

### 2026年11月9日 同步上游命令安全与合作准备支持

- 同步 `upstream/master` 的 6 个提交至 `59c1b56f2`。ReadyUp 支持合作模式按实际生还者人数或生还者队伍准备开局；对抗模式保留双队准备要求。
- 补齐准备、暂停、队伍聊天、计分和地图坐标命令的客户端有效性检查，控制台查询计分改用服务器输出；修复网络参数列表检查错玩家及无 Tank 时调试输出报错。保留本地多语言、Anne 暂停规则和 ConVar 可见性策略。
- 同步 Coinflip 重写：仅限游戏内玩家使用，未提供、非数字、零或负数骰面回退至 20；保留掷币和掷骰独立冷却，冷却聊天提示补齐现有七种语言。同步归档上游三个停用插件及源码，静态霰弹散布改用专用同名 gamedata。
- 将死亡丧钟第二关金属格栅下方的物品防掉落阻挡同时同步至 Zonemod 和 `zonemod_anne`。重新编译 9 个合并插件；准备条件与掷币/掷骰定向回归及 ConVar 可见性检查通过，未进行游戏内验证或部署。

### 2026年11月10日 同步上游 Charger、Ellis 修复与葡语翻译

- 同步 `upstream/master` 的 3 个提交至 `1ed611663`。`l4d2_charge_target_fix` 更新至 1.11，阻止生还者在 Charger 撞击后、捶打开始前的短暂窗口开枪或推击，并覆盖期间切换武器及倒地后拔出手枪的情况。
- `l4d2_ellis_hunter_bandaid_fix` 更新至 1.3；Ellis 从 Hunter 扑倒中起身时，玩家与机器人互换后继续保留起身动画加速修复。
- 新增 31 份巴西葡萄牙语翻译，共 334 个词条。本次上游没有 Zonemod stripper 变更，无需追加 Anne 地图适配。两个修复插件已重新编译，翻译语法、词条键名、格式参数及 ConVar 可见性检查通过；未进行游戏内验证或部署。

### 2026年11月10日 Anne 药役模式插件精简、废弃插件清理与 AI/扩展插件性能优化

- 删除 7 个废弃或高开销冗余插件及源码：`extend/savechat`（全局命令监听未过滤指令，导致任意客户端指令触发主线程同步打开与刷新日志文件，聊天记录已由 `chatlog.smx` 异步写入 MySQL）、`extend/attachments_api`（全服无任何插件调用其 Native，却每帧执行 `OnPlayerRunCmd`、`0.1s` 定时器并创建额外 `SetTransmit` 实体）、`extend/sbpp_sleuth`（服务器已禁用家庭组共享，动态公网/加速器共享 IP 关联易误判，且原版监听库名 `"sourcebans"` 与 `"sourcebans++"` 不一致长期失效；同步清理其白名单、翻译文件与 `nomysql` 发布打包项）、`fixes/l4d_unrestrict_panic_battlefield`（未启用任何 `MemoryPatch` 的空操作插件）、`fixes/lfd_both_fixSG552`（与 `l4d2_sg552_zoom_fix` 功能重复且每帧遍历武器类名）、`optional/AnneHappy/l4d2_si_ladder_booster`（已合并至 `l4d2_ai_ladder_boost`）及孤儿二进制 `optional/AnneHappy/anne_movement_diag.smx`。
- 精简 PVE 药役与战役衍生模式加载项：禁用冗余或纯 PVP 插件 `nosaferoomkits`、`l4d2_stats`、`l4d2_playstats`、`l4d2_tank_attack_control`、`l4d_texture_manager_block`、`l4d_equalise_alarm_cars`、高开销纯外观插件 `extend/Survivor_Legs`（100Tick 下每帧拷贝 22 项姿态参数并触发 `SetTransmit` 大量属性查询）以及重复加载的 `extend/rpg`、`fixes/l4d_tongue_block_fix`；修正 `fixes/annoyance_exploit_fixes.smx` 卸载路径，并在药役模式卸载 `l4d2_jockey_jumpcap_patch`、`l4d2_fix_firsthit`、`l4d2_fix_team_shuffle`、`l4d2_fullupdate_fix`、`l4d2_transition_info_fix` 等纯 PVP/真人特感对局插件；将 `confogl_reduce_finalespawnrange` 设为 `0`。
- 修复并优化重编译 32 个 Anne 与扩展插件：修复 `ai_jockey_2` 连跳将速度向量误作视角传给 `TeleportEntity` 及每帧分配 `ArrayList`、`l4d_target_override` 的 Charger 控制解除判断使用 `||` 导致恒为真、`ai_boomer_3` 将 Z 坐标清零后做视线射线检测、`ai_hunter_2` 的 `L4D2_IsVisibleToPlayer` 参数错误与视线夹角方向写反、`ai_smoker3` UserId 误传与每帧分配 `ArrayList`、`ai_spitter_3` 每帧无条件计算距离、`ai_charger3` 墙体射线过滤参数缺失、`SI_Target_limit` 每秒重复 `FindConVar`、`anne_cvar_shield` 全局通配命令监听、`witch_announce` 多人模式数组越界、`l4d_tank_damage_announce` 换图悬空句柄与整数除法、`sam_vs` 按键定时器风暴、`join` 误释放 `FindConVar` 句柄、`SpecListener` 判断取反与菜单句柄泄漏、`veterans` 32 槽位越界、`l4d_hats` 重复叠加 `SetTransmit` 钩子、`rpg` 打开菜单触发 `DumpAdminCache` 全表刷新与彩虹轮廓 `PreThink` 叠加及非管理员权限句柄报错、`ThirdPersonShoulder_Detect` 客户端轮询降频与仅查存活生还者、`Survivor_Legs` 过滤假客户端与非低头快速返回、`smoker_anim_fix` 热路径及 `l4d2_sg552_zoom_fix` 空武器实体检查。

### 2026年11月11日 地图投票完整广播

- 地图投票更新至 `0.9.5-custom`：设置下一张地图、更换战役和更换章节时，将全部符合条件的真人生还者与感染者一次性传给 `DisplayVote`，避免只有首名玩家收到投票。加入投票人数、队伍过滤与空名单的定向检查。

### 2026年11月11日 不购买过关奖励 native 校验

- `l4dstats_AddClientScore` 与兼容 native 收到 `nobuy_bonus` 时，统一校验真人生还者身份、本局奖励资格与准确金额，拒绝不符合条件的发分；复用正常结算的 `v3n` 公式记录，保持积分流水一致。

### 2026年11月11日 Tank 跑男检测定时器清理

- `l4d2_Anne_stuck_tank_teleport` 的跑男检测定时器因插件禁用或 Tank 计数为零而自行停止时，同步清空保存的句柄，避免后续换图清理再次删除失效句柄并报错。

### 2026年11月11日 恢复广告 flags 排除规则

- 恢复 `advertisements` 中显式 `flags` 的既有排除语义，避免原本面向普通玩家的广告反而只向被排除权限和 root 管理员显示。

### 2026年11月11日 text 与 Witch 播报编译清理

- 删除 `text` 未使用的 `IsTeamImmobilised` 与 `witch_announce` 未使用的 `g_iSurvivorLimit`，消除编译警告并同步重编译产物。

### 2026年11月11日 同步上游简体中文翻译修正

- 同步 `upstream/master` 的 1 个提交至 `a3f246ae5`。核对上游 26 份简体中文翻译，保留本地 46 个扩展词条及暂停、尸潮、人数投票等现有格式参数，避免覆盖 Anne 定制提示。
- 修正死亡冲锋的撞飞描述及空括号、残血空爆说明、1v1 命中率格式与拼接空格、跳过死亡计时的中文提示、Tank 控制权和回退进度说明，以及特感标签；Tank 选择名称占位符与根翻译保持一致。
- 本次没有 Zonemod stripper 或插件源码变更；翻译语法、词条保留和格式参数定向检查通过，未进行游戏内验证或部署。

### 2026年11月11日 药抗（ZoneMod）共享与修复插件热路径优化与缺陷修复

- 修复与加固 6 个 `fixes` 插件并重新编译：`l4d2_script_cmd_swap` 限制非服务器控制台且无 `sv_cheats`/`ADMFLAG_RCON` 权限的客户端执行 `script` VScript 指令，移除对原始脚本字符串的 `VFormat` 格式化解析并修正实体引用转换；`l4d2_spit_cooldown_frozen_fix` 移除 100Hz `OnGameFrame` 轮询，改为 `ability_spit` 触发单次 1.2s 定时器；`l4d2_rock_trace_unblock` 移除 `SDK_OnThink` 每帧分配 `DataPack` 句柄，修复 `ComputeClosestPoint` 原地覆盖 `vOrigin` 导致第 2 名起生还者线段失真的问题，并在卸载时还原内存补丁；`l4d2_lagcomp_manager` 用布尔位图记录 `tank_rock`，避免每次任意实体销毁都查询类名；`l4d_consistent_escaperoute` 关闭残留的 `DEBUG 1` 每回合导航区遍历并在卸载时还原补丁；`l4d2_charge_target_fix` 修复 `HandlePlayerReplace` 中 `replacee = -1` 触发的数组下标越界。
- 优化与修复 11 个 `optional` 药抗核心插件并重新编译：`l4d2_skill_detect` 修复特感每次复活无限叠加 `SDKHook_TraceAttack` 的严重泄漏、为 `OnEntityDestroyed` 增加岩石/女巫位图过滤（消除任意实体死亡时的双 `FormatEx` + `StringMap` 查询），并修复警报车 `ZC_HUNTER` 分支错写为 `ZC_SMOKER` 及 `ZC_CHARGER` 漏传翻译键名报错；`l4d2_horde_equaliser` 事件化维护 Tank 存活标志与 ConVar 缓存，避免 `OnGameFrame` 每帧遍历客户端，并修复四分之一进度提示的整数整除截断；`l4d2_hunter_no_deadstops` 增加突袭计数守卫使无 Hunter 飞扑时 `OnGameFrame` 零开销返回；`l4d2_uniform_spit` 用固定槽位池替代 `StringMap` 字符串转换与每跳 528 字节数组读写及每次实体销毁的类名检查；`l4d2_godframes_control_merge` 修复一维 `g_bBuckshot` 导致单发霰弹同时命中多名队友时漏算友伤的问题，并补齐事件槽位校验、换图句柄清理与 UserId 传递；`l4d2_stats` 修复多 Boomer 生成泄漏 `0.1s` 重复定时器的问题；`fix_engine`、`staggersolver`、`caster_assister` 在 `OnPlayerRunCmd` 首行增加按键位掩码短路过滤；`l4d2_blind_infected` 改用有限终点射线并跳过假客户端传输检查；`l4d2_ghost_warp` 在灵魂特感刷出/死亡/换队时立即卸载 `PostThinkPost` 钩子并修复空流向列表句柄泄漏。
- 合并前核验补齐状态生命周期：`l4d2_stats` 在换图与玩家进入槽位时清除 Hunter 扑跃标记，避免落地检测无法重启及空爆误报；`fix_engine` 在换图与断线时清除警告锁，避免解锁计时器取消后永久停止警告。

### 2026年11月11日 away 延迟切队与取消

- `join.smx` 升级到 1.8：`/away`（含 `/afk`、`/spec`、`/s`）改为延迟 3 秒切换旁观；被控时提示并拒绝，到点再次检查被控状态，若仍被控则取消切队。
- 预约后提示输入 `/join` 取消；`/join` 及加入生还者的同义命令优先撤销预约，不触发 Bot 补充或接管。重复旁观请求不会叠加定时器，换队、断线和换图会清理预约；新增六语提示并同步编译产物。

### 2026年11月11日 away 起身动画保护

- `join.smx` 升级到 1.8.1：通过 Left4DHooks 当前动画活动与待起身标志识别 Hunter 解控起身、Charger 撞飞及撞墙/砸地起身、Tank 拳击或石头击倒后的起身阶段；输入 `/away` 及 3 秒倒计时到点均检查，起身中提示并取消切队。保留 `/join` 取消与现有被控保护，新增六语提示并同步编译产物。

### 2026年11月11日 AnneHappy 与 AnneHappyPlus 一级枪械三段甜点重塑

- 重塑三把一级冲锋枪的距离生态位，两档站立 12 连发有效 DPS 均精准切分为消音 SMG（`0–300u`）→ MP5（`300–650u`）→ Uzi（`650–2500u`）：消音 SMG（`smg_silenced`）在 `AnneHappy` / `AnneHappyPlus` 下设为伤害 `29 / 31`、衰减 `0.87 / 0.875`、二段衰减起点 `gainrange` `250 / 255`、射程 `1400`、换弹 `1.90s`、站立/蹲姿/移动散布 `0.95° / 0.68° / 1.95°`、每发扩散 `0.21°`、最大散布 `28°`，专注 `0–300u` 近距离爆发；MP5（`smg_mp5`）弹匣与初始弹量（`clipsize` / `defclip`）统一改为 `60` 发、换弹 `2.70s`，两档设为伤害 `31 / 33`、衰减 `0.945 / 0.955`、`gainrange` `378 / 380`、射程 `1580 / 1600`、站立/蹲姿/移动散布 `0.48° / 0.28° / 2.65°`、每发扩散 `0.15°`，并配置 `penlayers 2`、`penpower 40`、`charpenmaxdist 350` 统治 `300–650u` 中距离架点与穿潮；Uzi（`smg`）两档设为伤害 `24 / 26`、射程 `2500`、衰减 `0.965` 且 `gainrange 0`、换弹 `1.55s`、站立/蹲姿/移动散布 `0.72° / 0.45° / 1.15°`、每发扩散 `0.13°`、最大散布 `18°`，统治 `650u+` 远距离压制与 `255–265u+` 满移速跑打。
- 调整对 Tank 的伤害顺位：普通档 Uzi / 消音 SMG / MP5 的 `tankdamagemult` 设为 `0.91 / 0.85 / 0.92`，加强档设为 `0.84 / 0.80 / 0.86`，使含换弹持续打 Tank 单人 DPS 顺位回归近距离消音第 1 → 中距离 MP5 第 1 → 远距离风筝 Uzi 第 1。
- 重塑两把一级单发霰弹枪甜点与整数扣血阈值：`AnneHappyPlus.cfg` 同步开启中心弹丸（`sgspread_center_pellet 1`）。普通档木喷（`pumpshotgun`）设为 `16×20=320`、`2.50°` 散布、`0.67` 衰减，铁喷（`shotgun_chrome`）设为 `21×14=294`、`1.75°` 散布、`0.79` 衰减，对 Tank 倍率均为 `0.85`，使两枪在 `100u` 内按逐颗整数扣血均达 `280 HP`（稳秒 `275 HP` Jockey 且铁喷满伤低于 `300` 避免两枪秒满血 Charger）并在 `160u` 完成远近交接；加强档木喷设为 `17×20=340`（`0.67` 衰减、`0.84` 对 Tank 倍率），铁喷设为 `18×17=306`（`0.78` 衰减、`0.85` 对 Tank 倍率），消除此前对 Tank 伤害倒挂。

### 2026年11月12日 Anne 版本推进至 2026-11测试版 并归档 2026-08 回退投票

- 将全部 Anne 模式（`annehappy`、`annehappy_hardcore`、`annehappy_shotgun`、`allcharger`、`alone`、`hunters`、`witchparty`）的 `AnnePluginVersion` 推进至 `2026-11测试版`，当前 `infected_control.smx` 版本更新为 `2026-11-12.1`（`BUCKET_CACHE_VER` 同步为 `2026-11`），四份版本投票菜单的最新项同步改为 `26-11月测试版` / `喷子硬核26-11月测试版`。
- 完整归档 2026-08 版本以供随时投票回退：保存独立源码 `infected_control26-08.sp`、`infected_control26-08/` 及编译产物 `infected_control26-08.smx`；按线上 `acd504625` 基线生成固化私有参数的 `ai_versions/26-08/`（含 `ai_smoker3`、`ai_hunter_2`、`ai_jockey_2`、`ai_spitter_3`、`ai_charger3`、`ai_boomer_3`、`SI_Target_limit`、`ai_tank3`、`smart_ai_rock` 与引擎参数恢复 `settings.smx` 及专用 gamedata）；新增 `cfg/vote/Anne/Anne26-08.cfg` 并在全部 Anne 版本投票菜单与 `unloadall.cfg` 接入 `26-8月版本` 回退选项。
- 扩展 `anne_ai_version.inc` 的版本解析器以兼容带后缀的测试版标签（如 `2026-11测试版`），将归档版本与动态 AI 难度可用性边界推进至 `2026-11`（内鬼模式 `2026-07` 边界保持不变），同步重编译 `text.smx`、`vote.smx` 与 `spawn_vote_menu.smx`。积分结算、RPG 与内鬼配额等数据库功能不受测试版后缀影响，地图速通记录按 `2026-11测试版` 自动分桶隔离。

### 2026年11月12日 Anti-Bait 计入胖子喷吐胆汁破绽状态

- `infected_control.smx` 升级到 `2026-11-12.2`（仅作用于当前 `2026-11测试版`，已归档的 `2026-08` / `2026-07` 保持不变）：Anti-Bait 在采样生还者状态时新增 Boomer 胆汁（`m_itTimer` 处于有效 IT 状态，含喷吐与爆炸溅射）判定并计入 `vulnerableCount`。若任意生还者处于被胖子喷的状态，16 秒基础倒计时到点时不再进入 Anti-Bait 无限延长等待而是直接放行下一波；若已在延长等待中有人被喷，则在释放确认窗口后解除等待并立即刷出下一波，站立状态的被喷生还者仍正常参与队形、推进与跑男统计。

### 2026年11月12日 硬核药役开放 MP5 并与一级冲锋枪共享 3 把上限

- `annehappy_hardcore` 将 `weapon_smg_mp5` 从禁用列表移入一级冲锋枪限枪组（`l4d_wlimits_add 3 1 weapon_smg_silenced weapon_smg weapon_smg_mp5`）：全队最多同时持有 3 把冲锋枪，不限制具体枪种组合（可拿 3 把 MP5、3 把 Uzi/消音或任意混搭，且已持冲锋枪的玩家可在三把冲锋枪间自由换枪）。
- 同步移除硬核 `shared_settings.cfg` 中将 `smg_mp5` 替换为 `smg_silenced` 的规则，并对齐 Zonemod 与普通药役加载 `l4d2_allow_cs_weapons.smx`、`l4d2_weapon_spawn_variety.smx`（`director_cs_weapon_spawn_chance 1.0`），同时在 `cfg/vote/weapon/zonemod.cfg` 补齐 `sm_weapon smg_mp5 defclip 60`。

### 2026年11月12日 修复事件绕行地图沿路无药

- 修复 `f37459fe6` 引入的补药路线回归：地图逃生主路可能比全图最短 Nav 路径更长，导致 C2 第四关等地图的路药被误判偏离主路，补药也全部被拒绝。`confoglcompmod` 对标有 `ESCAPE_ROUTE` 的区域仍检查起点到药点、药点到终点的生还者可达性，但不再用全图最短路的绕路上限排除；其他区域继续使用原绕路限制。补药数量、进度范围、避门和避弹药堆规则保持不变。

### 2026年11月12日 恢复药役防利用与内鬼体验插件并拆分 chatlog 纯聊天与命令关键词过滤审计

- 恢复药役与合作衍生模式此前误精简的插件与救援关出生距离：保留 `fixes/l4d2_fullupdate_fix.smx`、`fixes/annoyance_exploit_fixes.smx`、`fixes/l4d2_jockey_jumpcap_patch.smx` 不卸载；恢复加载 `optional/l4d_texture_manager_block.smx`、`optional/l4d2_stats.smx`、`optional/l4d2_tank_attack_control.smx`、`optional/l4d_equalise_alarm_cars.smx`；将各 Anne 模式的 `confogl_reduce_finalespawnrange` 恢复为 `1`；恢复并优化重编译 `fixes/lfd_both_fixSG552.smx`（未开镜时 `OnPlayerRunCmd` 直接短路返回，补充动态弹匣容量兼容、空实体与卸载补丁还原保护）。
- `extend/chatlog.smx` 升级到 `1.5`：将纯玩家聊天与命令/事件审计彻底分表——公开检索的 `chat_log` 仅保留纯聊天文本，所有以 `!`、`/` 开头的聊天命令（前置挂载 `say`/`say_team` 监听避免被 `bequiet` 或 `server` 提前吞掉）与控制台 `sm_` / `sm` 命令统一监测并异步写入 `chat_audit_log`（同时保留进出服 IP/国家码/断线原因、`callvote` 踢人目标解析、暂停、2 秒节流的安全门开关、闲置与脱敏赞助触发词）；默认关闭回合与地图起止噪音（`sm_chatlog_audit_lifecycle 0`），`chat_audit_log` 自动保留 `1 MONTH`（过期记录自动清理），共享屏蔽表 `chat_audit_ignore` 支持“精确命令 (`cmd`) + 包含关键词 (`keyword`)”双模式并在上传前按内存规则直接拦截（预置 122 条默认命令，启动、换图、有人在服每 60 秒及 `sm_chatlog_reload_ignore` 与 NewAnneWeb 后台同步）；同步更新 `database.sql`。

### 2026年11月12日 调整动态 AI 难度各档 Smoker 拉舌前摇

- 调整 `dynamic_ai_difficulty.cfg` 六档 `smoker_tongue_delay`：简单 `1.5`、普通 `1.5`、困难 `1.0`、专家 `0.5`、极限 `0.0`、音理 `0.0`（原为 `1.0 / 1.0 / 1.0 / 1.0 / 0.5 / 0.0`），并将 `annehappy`、`annehappy_hardcore`、`annehappy_shotgun`、`alone` 的 `shared_cvars.cfg` 专家基线同步更新为 `0.5`。

### 2026年11月13日 c13m4 Anne 救援补给补足 4 瓶

- `c13m4_cutthroatcreek` 的 Anne Stripper 在原救援补给区域新增 2 个固定止痛药点，固定药量由 2 瓶增至 4 瓶；沿用现有 `mapinfo.txt` 救援区域判定。

### 2026年11月13日 恢复 Anne 空爆枪数播报

- 恢复 Anne 共用配置中的 `optional/l4d2_stats.smx` 加载，使普通、硬核、喷子及共用该配置的衍生模式重新显示 Hunter 空爆枪数与助攻伤害；明确 `l4d2_skill_detect.smx` 不提供空爆枪数，不能完全替代本插件，继续使用现有多语言播报。
### 2026年11月13日 新增低开销枪械平衡统计插件与数据库表

- 新增 `extend/l4d2_weapon_balance_stats.smx` 并加入 `cfg/sharedplugins.cfg`，在生还者离开安全区进入实战后按固定数组统计 19 把枪械的分距离（`0–160u` / `160–300u` / `300–650u` / `650–1200u` / `1200u+`）、稳射与移动跑打姿态、玩家积分分段、去溢伤有效伤害、单发霰弹阈值（近满血一枪秒杀与剩 1–15 血未秒）、穿透追加命中、主动换枪流向及 Tank 战实战输出（不统计友伤）；所有计数仅在回合结束或换图时通过 `anne_db` 的 `l4dstats` 共享连接异步事务汇总写入 `weapon_balance_configs`、`weapon_balance_daily`、`weapon_balance_usage_daily`、`weapon_balance_swaps_daily` 与 `weapon_tank_fights`（同步更新 `database.sql`）。
- 为 `optional/l4d2_weapon_attributes.smx` 补充只读可选 Native `L4D2WA_GetWeaponTankDamageMult` 与 `L4D2WA_GetWeaponReloadDurationMult`（配套 `include/l4d2_weapon_attributes.inc`），供统计插件采集当前生效的配置快照与指纹哈希并接入 NewAnneWeb `/stats/weapons/` 展示。

### 2026年11月14日 新增 MP5 快速购买指令

- RPG 商店完整版与无数据库版新增 `!mp5`、`/mp5`（控制台 `sm_mp5`），参考 Uzi、消音 SMG 共享首次免费资格，后续沿用各版本现有 MP5 售价（完整版 50 B、无数据库版 100 B）。菜单与快捷指令共用购买处理，沿用商店开关、B 数消费开关和 15 秒购买冷却；购买失败不消耗免费资格，使用现有多语言提示。
### 2026年11月15日 枪械平衡统计支持按模式、难度与刷特配置独立记录

- `extend/l4d2_weapon_balance_stats.smx` 升级至 `1.1.0`：在原有玩法模式（`ruleset_key`）与武器配置快照的基础上，新增难度类型（`difficulty_type`：`anne_ai` / `game` / `none`）、难度档位（`difficulty`：Anne 动态 AI 0–6 档或原版游戏 0–3 档）、特感数量（`si_count`）与刷特间隔（`si_spawn_time`）维度。
- 内存统计桶继续保持单套定长数组与热路径 O(1) 零分配累加，并通过监听模式、动态 AI 锁档、游戏难度及刷特 ConVar 变化在下一帧自动刷新活跃上下文；当回合中设置发生切换且存在未落库数据时，先异步冲刷旧上下文再切换新桶，避免动态难度出安全门定档时序或投票改配造成串桶，Tank 战也会锁定开战时的环境快照。
- 同步更新 `database.sql` 与插件自动建表/平滑升级逻辑：为 `weapon_balance_daily`、`weapon_balance_usage_daily`、`weapon_balance_swaps_daily` 与 `weapon_tank_fights` 补齐上述 4 个维度字段、联合主键与查询索引，已有旧表在建连校验时会自动 `ALTER TABLE` 兼容升级，并对接 NewAnneWeb `/stats/weapons/` 提供分模式/难度筛选及单武器跨难度表现对比。

### 2026年11月15日 修复枪械统计入库阻断与伤害归因

- `l4d2_weapon_balance_stats.smx` 更新至 `1.1.1`：异步数据库回调改用连接世代校验，修复临时句柄比较导致建表成功后始终无法入库；利用已有计时器重试连接和表结构校验，切换模式或难度时先结算霰弹、成功提交旧桶后再更新环境标签，数据库未就绪时暂停新环境采样，避免串桶。
- 感染者任何来源的伤害都会更新血量缓存，修正火伤或机器人伤害后枪械尾刀的有效伤害虚高；Tank 尾刀按事件武器和伤害类型归因并去重，取消按当前手持枪猜测。普通感染者与女巫改由 SDK 预伤害钩子取得扣血前生命快照，榴弹依据实际投射物识别；霰弹多目标去重独立于阈值槽容量，开火分母优先读取实际弹丸数。
- 补充动态 AI 插件卸载后的残留 ConVar 防护、回合结束后停止采样、热加载实体扫描与采样计时器，以及跨服务器 Tank 战 ID 随机会话前缀。写入失败或卸载时未确认完成的批次保存至 `addons/sourcemod/data/weapon_balance_failed_*.sql`，包含原始环境；恢复前须核对原事务是否已提交，避免重复累计。增加 `scripts/test_weapon_balance_stats.py`，在模拟宿主中执行实际插件函数的伤害、霰弹、上下文和回调回归检查。
- 旧表新增难度字段时默认标记为 `unknown`（未定档/旧记录），防止将无法追溯难度的历史样本误归为原版简单难度。

### 2026年11月16日 枪械平衡统计支持按 Anne 版本独立分桶

- `extend/l4d2_weapon_balance_stats.smx` 升级至 `1.2.0`：在 4 张统计与 Tank 战明细表（`weapon_balance_daily`、`weapon_balance_usage_daily`、`weapon_balance_swaps_daily`、`weapon_tank_fights`）中新增 `anne_version` 维度列并纳入联合主键与查询索引，同步更新 `database.sql` 与连接期自动 `ALTER TABLE` 升级逻辑（历史旧表及已有 `idx_w*_mode_diff` 索引会自动重建补齐）。
- 仅在 Anne 模式或 `text.smx` 运行时采集 `AnnePluginVersion`，切换至非 Anne 模式时自动清空为空串，避免卸载残留 ConVar 污染记录；局内投票切换 Anne 版本时同步先结清霰弹并冲刷旧桶再切换上下文，Tank 战同步锁存开战时的 Anne 版本，保持 `config_hash` 纯粹用于枪械参数快照对比。

### 2026年11月16日 削弱 Uzi：换弹放慢并统一，移动散布与距离衰减加重

- 依据枪械平衡统计（最近 14 天）：AnneHappyPlus 中 Uzi 持有占比 39.7%，远高于消音 SMG 的 12.3% 和 MP5 的 8.7%，持有每秒有效伤害高 14–23%，且新人、进阶、主力三档玩家都领先；普通 AnneHappy 中领先幅度较小（7–14%）。
- `cfg/vote/weapon/AnneHappyPlus.cfg` 与 `cfg/vote/weapon/AnneHappy.cfg` 的 Uzi 改为同一组手感参数：`reloadduration` 1.55 → 1.75（两个模式一致），`rangemod` 0.965 → 0.95，`maxmovespread` 1.15 → 1.35。
- 伤害、射速、站立与蹲伏散布、每发扩散和 Tank 倍率不变，Uzi 换弹仍是三把冲锋枪中最快的。
- 按理论模型并以实战距离分布加权，Uzi 含换弹持续输出站立时约降低 5%，移动时约降低 12%；站立时 MP5 在约 250–695u 小幅领先（500u 约高 6%），移动射击时 Uzi 仍从约 205u 起领先，但 325u 移动输出降为站立的约 89%。

### 2026年11月17日 加强消音 SMG：更准、衰减推迟，接住喷子之后的距离

- 依据枪械平衡统计（最近 14 天）：消音 SMG 在两个模式里持有每秒有效伤害都是三把冲锋枪最低（AnneHappyPlus 44.9、AnneHappy 33.1），AnneHappyPlus 中持有占比只有 12.3%。按弹道模型，它在任何距离都不是五把主武器里输出最高的：0–180u 被木喷和铁喷压住，再往后是 MP5 和 Uzi。
- `cfg/vote/weapon/AnneHappyPlus.cfg` 与 `cfg/vote/weapon/AnneHappy.cfg` 的消音 SMG：`minstandspread` 0.95 → 0.80，`minduckspread` 0.68 → 0.55，`spreadpershot` 0.21 → 0.17，`maxmovespread` 1.95 → 1.70，`gainrange` 255/250 → 320（两个模式一致）。
- 伤害、射速、射程、换弹和 Tank 倍率不变。
- 按理论模型，AnneHappyPlus 中消音在站立约 255–310u、移动约 215–255u 成为输出最高的主武器；300u 站立含换弹输出约提高 8%，400u 约提高 13%。按实战距离分布加权，持续输出站立约提高 14%，移动约提高 20%（模型按满速计算移动惩罚，实际移动提升会更小）。

### 2026年11月17日 喷子蹲下散布从 0 调到 0.4

- 按弹道模型，木喷和铁喷原生蹲下散布为 0，蹲下后整个弹丸图案正对准星，铁喷蹲下时在约 230–390u 都是五把主武器里输出最高的，消音 SMG 蹲着打时在任何距离都排不到第一。
- `cfg/vote/weapon/AnneHappyPlus.cfg` 与 `cfg/vote/weapon/AnneHappy.cfg`：`pumpshotgun` 与 `shotgun_chrome` 新增 `minduckspread 0.4`（原生 0）。站立散布仍为 0.8，蹲下依旧比站立准。
- 只影响蹲下射击：木喷 160u 内不受影响，铁喷蹲下打 250u 的单喷期望约 268（仍高于 250 血），300u 从约 263 降到约 236。
- 按理论模型，AnneHappyPlus 蹲下时各距离输出最高的主武器变为：木喷 0–200u、铁喷 200–300u、消音 SMG 300–350u、MP5 350–600u、Uzi 600u 以外。喷子使用固定环形弹道，模型把武器散布与弹丸散布叠成均匀椭圆，实际影响可能小于估算。

### 2026年11月17日 MP5 重新定位：站定打中远距离

- MP5 和 Uzi 原来都是"300u 以外"的冲锋枪：站立时 MP5 只在约 320–690u 小幅领先（500u 约高 6%），更远是 Uzi；移动时 MP5 在任何距离都不领先，换弹还最慢。实战里 MP5 在 AnneHappyPlus 的持有占比只有 8.7%。
- `cfg/vote/weapon/AnneHappyPlus.cfg` 与 `cfg/vote/weapon/AnneHappy.cfg` 的 MP5：`gainrange` 380/378 → 600，`range` 1600/1580 → 2200，`maxmovespread` 2.65 → 2.2（两个模式一致）。伤害、射速、弹匣、换弹和 Tank 倍率不变。
- 定位按姿态分开：MP5 负责站定或蹲下的中远距离，Uzi 负责边走边打。按理论模型（AnneHappyPlus），站立时 MP5 从约 320u 领先到约 1170u（原来到约 690u），蹲下时从约 350u 领先到约 980u；移动时仍由 Uzi 从约 260u 起领先，MP5 移动命中率 50% 的距离从约 360u 提到约 410u。
- 按 MP5 实战距离分布加权，站立持续输出约提高 6%；移动部分模型估算约提高 30%，但模型按满速计算移动惩罚，实际提升会小得多。

### 2026年11月17日 枪械平衡统计的姿态拆成静止、蹲下、慢走、跑动四档

- `extend/l4d2_weapon_balance_stats.smx` 升级到 1.3.0（在 1.2.0 的分桶基础上）。原来只按水平速度 50u/s 分成"站/蹲稳射"和"移动"两档，按住走路、蹲走和满速跑都算移动，站立和蹲下也混在一起，无法看出散布调整的实际效果。
- 新分档：在空中按跑动算；蹲下（`FL_DUCKING`）单独一档；站立时水平速度 ≤50u/s 为静止，≤130u/s 为慢走（按住走路 85、蹲走 75），>130u/s 为跑动（跛行 150、正常跑 220）。
- 写库时新数据的 `move_state` 记为 2 静止、3 蹲下、4 慢走、5 跑动；旧数据的 0（站/蹲稳射）和 1（移动）保持原意，表结构不变。网站需同时更新，否则会把新数据的慢走和跑动误算成稳射。

### 2026年11月18日 Confogl 核心模块改动（已撤回）

- 11 月 23 日撤回此次 Confogl 模式判断、计分半场判断以及 BossSpawning / GhostTank 的 PvE 行为改动；源码和 `confoglcompmod.smx` 均恢复到合并前版本。

### 2026年11月22日 依据 9 天枪械统计复核冲锋枪方案：AnneHappyPlus 消音衰减再推迟，普通模式木喷装填加快

- 复核数据：枪械平衡统计 11 月 14–22 日（对应当前上线数值），持有时间 AnneHappy 约 1172 小时、AnneHappyPlus 约 747 小时。AnneHappyPlus 中 Uzi 持有占比从首日约 48% 升到近几日 56–67%（9 天合计 55.1%）；主力玩家持有每秒有效伤害为 Uzi 56.4、铁喷 51.7、木喷 51.1、MP5 49.9、消音 45.6。普通 AnneHappy 主力玩家为 Uzi 39.9、铁喷 39.8、MP5 38.0、木喷 37.7、消音 36.1。
- 实测拆解：Uzi 的领先主要来自开火量（AnneHappyPlus 每分钟持有 347 发，消音 306、MP5 261），其次是命中率。约一半的冲锋枪命中发生在 300–650u，0–160u 只占一成左右；消音在 300–650u 的单发有效伤害已与 Uzi 持平，命中率还低 7–10%。移动散布对实战命中率影响很小：MP5 移动散布 2.65、Uzi 1.15，两者移动命中率只差 1–2 个百分点。
- 结论：11 月 16–17 日的 Uzi、消音、MP5 与喷子蹲下散布调整保持不变。用实测数据标定后估算，普通模式五把主武器的持有每秒有效伤害会落在约 38–40；AnneHappyPlus 中 Uzi 约 54、MP5 约 51.5，但消音只到约 48，仍明显落后。
- `cfg/vote/weapon/AnneHappyPlus.cfg`：消音 SMG `gainrange` 320 → 450（普通模式仍为 320）。伤害、`rangemod` 和 Tank 倍率不变。预计 AnneHappyPlus 消音的持有每秒有效伤害到约 49.4。
- `cfg/vote/weapon/AnneHappy.cfg`：木喷 `reloaddurationmult` 0.9 → 0.8（铁喷仍为 0.9），预计木喷输出提高约 3%。普通模式里木喷 9 天每天的持有每秒有效伤害都低于铁喷（合计 33.9 对 36.1），木喷换成铁喷 629 次、反向只有 308 次。AnneHappyPlus 两把喷子输出接近，不改。
- 以上为估算，未在游戏内实测。上线后需按新数据复核，尤其是 AnneHappyPlus 的 Uzi，预计仍比喷子和 MP5 高约 4%。

### 2026年11月22日 修复药役暴风骤雨开局漏删医疗包

- 为 `c4m1` 的开局医疗包桌补上独立的安全屋判定区域。停载 `nosaferoomkits.smx` 后，桌上的四个医疗包落在原判定框外，现由 `l4d2_saferoom_item_remove.smx` 按现有药役规则清理。

### 2026年11月23日 硬核药役降低 MP5 刷新占比

- `l4d2_weapon_spawn_variety.smx` 新增 `l4d2_spawn_variety_mp5_keep`（默认 1.0，即引擎原始概率，Zonemod 等其他模式不变）：随机武器池抽到 MP5 时按该概率保留，否则改为 Uzi 或消音冲锋枪。只作用于随机池抽取结果，不影响指定放置的 MP5。
- `annehappy_hardcore` 设为 0.5：每个冲锋枪刷新点的 MP5 概率由 1/3 降到约 1/6，Uzi 和消音各约 5/12。全队 3 把冲锋枪上限、换枪规则与 MP5 参数不变。
- 以上为按概率推算，未在游戏内实测。

### 2026年11月23日 普通 AnneHappy 同步消音 SMG 的中距离增强

- `cfg/vote/weapon/AnneHappy.cfg` 的消音 SMG（`smg_silenced`）将 `gainrange` 从 320u 提高到 450u，与 AnneHappyPlus 一致，推迟额外距离衰减。基础伤害、`rangemod`、散布和 Tank 倍率不变。

### 2026年11月23日 修改 Tank 刷新位置不再需要封禁权限

- 通用版和 Anne 版的 `!ftank` 改用普通管理员权限（`b`），不再要求封禁权限（`d`）。玩家不能直接改位置；`!ftank 0` 禁刷仅限免疫等级高于 90 的管理员。`!fwitch` 和玩家投票不变。

### 2026年11月25日 修复胆汁穿透插件导致的服务器卡顿

- `l4d2_vomit_collision_fix.smx` 上游 v1.1 在 Boomer 持续喷吐、且有被喷的生还者倒地或被 Hunter/Charger 控住时，每个 tick 都要给所有玩家（含全部特感 Bot）重新挂载再拆除 Hook，特感多时会造成明显的 `sv` 卡顿。现改为条件出现时只挂载一次，保持到没有被喷且倒地/被控的生还者后（每秒检查一次）再拆除。胆汁穿过倒地/被控生还者的效果不变。

### 2026年11月25日 SourceBans 不再加载已到期的管理员

- `sbpp_main.smx` 从数据库加载管理员时跳过 `sb_admins.expires` 已到期的记录（`0` 仍为永久），备份的 `sb_admins.cfg` 也一并记录到期时间；`sbpp_admcfg.smx` 在数据库不可用、改读备份时同样跳过已到期的管理员。
- 加载后会撤销 SourceBans 已标记到期、但仍由 `admins_simple.ini` 等其他来源授予的管理员（同时匹配 `STEAM_0`/`STEAM_1` 写法），避免网站到期后游戏内仍可使用管理员权限。
- 服务器运行中有管理员到期时，会在到期后约 1 秒自动重建管理员缓存，不必等换图或网站下发 `sm_rehash`。

### 2026年11月25日 更新 L4D2 服务端扩展

- SendTable 升至 1.0.2，修复 Valve 11 月更新后 Linux 和 Windows 服务端的启动崩溃。
- 同步 SourceMod 1.12.0.7263、Metamod:Source 1.12.0-git1230、Stripper:Source 1.2.2-git161、SourceScramble 0.8.2.2、BuiltinVotes 0.8.1、cutlrbtreefix 0.3.2 和 RIPExt 1.3.2。Linux 版 Stripper 和 BuiltinVotes 静态链接 C++ 运行库，以兼容 Valve 随服务端附带的运行环境。

### 2026年11月26日 c 权限位只管踢人、换图和改克/女巫，赞助服服主可单独分配

- `c` 权限位现在只用于踢人、换图和改 Tank/Witch 位置：`sm_ftank` 由 `b`、`sm_fwitch` 由 `d` 改为 `c`；`sm_map`、管理员菜单的换图项和 `!maps` 中直接选章节由 `g` 改为 `c`；管理员菜单 `sm_admin` 由 `b` 改为 `c`，菜单里只会显示本人有权限的项目。
- `sm_kicktank`（多 Tank 时踢到只剩一只）、`sm_swap`/`sm_swapto`/`sm_swapteams`（换队）由 `c` 改为 `b`；帽子菜单与自动帽子默认由 `c` 改为 `f`；全服聊天的管理员每日额度和“找队友”开关由 `c` 改为 `b`。付费管理员（`abcdfgjk`）可用的功能不变。
- 只有 `c` 的管理员不再被视为“管理员身份”：不受 `rpg` 防踢保护，可以被投票踢，也不能借此阻止别人投票踢自己；轮廓、皮肤（需 `f`）以及其他特权同样拿不到。
- 只给 `c` 的管理员（如 `"10:c"`）可以踢人、换图、移动 Tank/Witch 位置；免疫低于付费管理员时踢不了付费管理员，`sm_ftank 0`/`sm_fwitch 0` 关闭仍需免疫 90 以上。
- `sbpp_main.smx` 撤销 SourceBans 已到期管理员时，保留只有 `c` 的身份，只撤销带其他权限位的。
- `admin_groups.cfg` 新增 `ServerGuest` 组（只有 `c`，免疫 10），服主在 `admins_simple.ini` 写 `"STEAM_x:x:xxx" "@ServerGuest"` 即可分配上述权限。

### 2026年11月27日 新增可选插件：AI Boomer 改走真人喷吐算法（默认关闭，未加入任何模式）

- 新增 `optional/AnneHappy/l4d2_boomer_human_vomit.smx` 和 gamedata `l4d2_boomer_human_vomit.txt`。引擎 `CVomit::UpdateAbility` 对 AI Boomer 每 tick 生成一颗胆汁粒子，真人则当帧射线判定命中；开启后 AI Boomer 也走真人的判定，不再生成粒子实体。
- 开关为 `l4d2_boomer_human_vomit`，默认 0（引擎原样）；卸载插件时自动还原。管理员可用 `sm_boomer_human_vomit_status` 查看补丁状态。服务端二进制更新导致字节校验失败时只记一条错误并保持原样，不影响加载。
- 线上二进制实测：关闭时每口胆汁约生成 160 个粒子实体，开启后为 0；同一测试场景下，开启后喷吐全部命中，关闭时没有命中。开启后命中是当帧结算、没有飞行时间，AI Boomer 会明显变强，暂不加入任何模式。

### 2026年11月27日 修正枪械平衡统计（1.4.0）

- 本版开始从每次持枪首次命中该 Tank 起计参战人秒，切枪、换目标、离场或战斗结束时结算。NewAnneWeb 同时显示同枪队伍 DPS、单人持枪 DPS 和参战人秒，历史记录仍可查看队伍 DPS。
- 霰弹命中射前血量至少 90% 的特感或女巫时，每枪每目标计一次。秒杀率纳入所有未秒杀的命中。看板分开显示静止站立、蹲下、慢走、跑动与旧版姿态，新增指标从新版插件采样起算。

### 2026年11月27日 枪械平衡统计新增个人分武器数据（1.5.0）

- 新增按玩家记录的分武器统计，写入新表 `player_weapon_daily`（每人每天每把武器一行使用数据，外加普感、特感、Tank、Witch 各一行命中数据）和 `player_combat_rounds`（每人每回合一行汇总）。命中、爆头、伤害、击杀的判定和全服武器统计完全一致，霰弹的命中和爆头按弹丸计。
- 新增"命中射击"计数：同一发子弹穿透多个目标、同一枪霰弹打中多个目标都只算一次，用来计算开枪命中率。原有的爆头击杀和击杀计数不变，网页上原来的爆头率照常显示。
- 回合结束、换图、断线时写入；闲置或换队时先保存当天的分武器数据，回合汇总等回来后继续累计。只记录真人生还者，SteamID 格式与 `players` 表一致。
- 新增开关 `sm_weapon_balance_player_enable`（默认 1）和 `sm_weapon_balance_player_min_shots`（默认 20，单回合开枪少于该值时不写回合汇总）。只在已有回调里多做计数，不新增 hook，写库沿用原来的异步事务和共享数据库连接。
- 新增 native `L4D2WBS_GetRoundUid`（`include/l4d2_weapon_balance_stats.inc`），供其他插件取得与 `player_combat_rounds.round_uid` 相同的回合编号。

### 2026年11月28日 枪械平衡统计个人数据按武器配置区分（1.5.1）

- `player_weapon_daily` 和 `player_combat_rounds` 新增 `weapon_config` 列，记录当时的武器配置（`l4d2_player_attr_db_weapon_config`，如 AnneHappy、AnneHappyPlus、zonemod、Coop），个人日表的主键也加入这一列。同一玩家在不同武器配置下的命中率、爆头率分开统计，网页可以按武器配置筛选。
- 已用 1.5.0 建好的表会在插件启动时自动加列并重建主键，旧行的武器配置记为空（显示为未知配置）。

### 2026年11月27日 Little Anti-Cheat 合入上游修复，新增管理员提示和接口

- 霰弹、穿透或爆炸一次打死多个目标时，同一枪只做一次瞄准检测。旧版会对每个死者各查一次，重复累计检测次数，更容易误封。
- 新增 `lilac_cheat_warning`（默认 1）：玩家第二次起被判定疑似 Aimbot、Aimlock 或 Bhop 时，在聊天栏提醒在线管理员。提示文字支持简中、繁中、英语、日语、韩语、越南语。
- 修正噪音道具检测遍历实体时用错上限，原来可能漏查编号较大的实体。
- 新增 `include/lilac.inc`，其他插件可以接收 LAC 的检测和封禁事件。
- 以上修复来自上游 1.7.4 和 HarryPotter（fbef0102）维护的分支；本仓库原有的数据库共享连接、内鬼模式连跳豁免和默认值不变。
- 瞄准检测默认只有同时出现至少两种证据（角度重复、甩枪、自动开火、总转角过大）时才计入封禁次数；只有一种证据的检测仍记日志并提醒管理员，但不计数，数据库里记为 `aimbot_weak`。按最近半年线上记录回放，旧规则会封禁 26 人（实际封禁 25 人），新规则只会封禁其中 1 人。新增 `lilac_aimbot_single_evidence`（默认 0），设为 1 恢复旧行为。

### 2026年11月27日 修复 Jockey、Charger 和刷特提前倒计时的几处判定错误

- `ai_jockey_2.smx`：骑上人后对附近生还者造成的硬直，原来把方向向量当成冲击源坐标传给引擎，旁边的人会被推向世界原点附近的方向；现在以被骑者的位置为冲击源，旁边的人会被正确推离。
- `ai_jockey_2.smx`：`ai_JockeySpecialJumpChance`、`ai_jockeyNoActionChance` 和 `ai_JockeyBackVision` 设为 0 时仍有约 1% 的概率触发，现在 0 表示完全不触发、100 表示必定触发。
- `ai_charger3.smx`：判断"附近有人在盯着 Charger"时，拿近战武器的生还者判完近战距离后又被套用枪械射程，导致几乎从不计入；现在近战只按近战距离判断。
- `ai_charger3.smx`：判断目标前方是否有致死区时，原来的射线会跳过所有 trigger，`trigger_hurt` 分支从未生效；现在单独检查下落路径上是否穿过 `trigger_hurt`。
- `infected_control.smx`：传送监督把看不见的特感踢掉排队重刷时会先扣掉场上数量，提前开始基础倒计时的低压判断因此会把正在传送的特感当成已被击杀；现在排队传送的特感仍按本波存活计入低压阈值，传送本身既不会提前、也不会推迟倒计时。

### 2026年11月27日 join 插件：SteamID 未通过验证的玩家只能旁观

- 玩家的 SteamID 还没通过 Steam 验证（或只拿到 `STEAM_ID_` 开头的占位值）时，不能加入生还者或特感队伍，也不能接管 bot，只能旁观；`!join`、`!inf`、`jointeam`、`chooseteam` 和接管 bot 都会被拦下并提示原因。被引擎或其他插件直接放进队伍时，会立即移回旁观。
- 验证通过后聊天栏提示可以加入。进服 60 秒后仍未通过验证会被踢出并提示重连；服务器自己连不上 Steam 时只拦截不踢。
- 同一次连接里只要验证过一次，之后章节过关、换图都直接放行，不用重新等验证。SourceMod 每次换图都会清掉验证状态再重新验证，如果每次都拦，过关后会有一段时间进不了队伍。
- 新增 `join_require_steam_auth`（默认 1）和 `join_steam_auth_timeout`（默认 60 秒，0 为只拦截不踢）。提示支持简中、繁中、英语、日语、韩语、越南语。
- 原因：Little Anti-Cheat 过去半年有 141 条检测记录落在占位 SteamID `STEAM_ID_STOP_IGNORING_RETVALS` 上，对应 72 个不同 IP，封禁可能落到别人身上。

### 2026年11月27日 重构目标选择插件 l4d_target_override（3.1），只在 Anne 系列模式加载

- 重写 `optional/AnneHappy/l4d_target_override.smx`，只保留 Anne 实际用到的逻辑：去掉 L4D1 支持、模式开关和搜索方式等 cvar（`l4d_target_override_allow/modes/specials/type/team/forward` 等已删除，相关 `confogl_addcvar` 一并移除），固定为全职业接管、在特感可见范围内按距离挑人。各职业的选人顺序和数据配置 `data/l4d_target_override.cfg` 里用到的取值不变；Anne 配置没用到的选人顺序（6、8、9、11、13~17）和 `voms`、`range`、`incap 2` 已删除，配置里写了不支持的顺序会被忽略并记错误日志。架机枪的生还者不再被排除，按普通生还者参与选人。
- 不再在普通战役、写实、`mutation4` 和 `purecoop` 模式加载，这些模式改回游戏原生选目标。Anne 系列（annehappy、hardcore、shotgun、alone、allcharger、hunters、witchparty）照常加载。
- 生还者状态（被控、倒地、挂边、胆汁、安全屋）改为实时读取，不再依赖事件记录，避免事件没复位时把人误判成被控。修正“被控生还者”顺序的判断写错，原来没被控的人也可能被选中。
- 特感看不见任何合适的人时（Anne 的特感大多刷在视线外），原来直接交给游戏原生选目标，被控、安全屋和锁定上限都不生效；现在先让游戏按寻路选，选中的人不符合规则或已锁满时，在全队里按同样规则重新挑。Tank 和 AI 插件已经改写过目标的情况不受影响。
- 所有合适的人都已锁满时，分给超出上限最少（同数取最近）的人，不再全部叠到同一个人身上。
- 特感已锁定的目标被控、倒地或进安全屋后，不再继续锁着这个人，会立即重新选；特感死亡、换队或断线时立刻从锁定计数里移除。
- 新增 `AnneTarget_*` 接口：控制类特感共用一个锁定上限，由 `SI_Target_limit.smx`（2.0）一次推送，换图或 `sm_to_reload` 不会再把上限清零。`SI_Target_limit`、`infected_control`、`ai_tank3`、`spechud` 和各特感 AI 已改用新接口；旧接口保留，供 26-07/26-08 回滚版继续使用。
- 新增管理员命令 `sm_to_status`，在控制台查看每个生还者被几只特感锁定、各特感当前目标和上限。

### 2026年11月28日 Charger、Jockey、Spitter、Boomer 的 AI 行为改进

- `ai_charger3.smx`：算冲锋提前量、最后一跳落点和博弈判断时，目标速度改用最近 0.12 秒的平均位移速度，不再直接用引擎的瞬时速度，瞄点不会因为生还者微调走位而在目标两侧来回跳。
- `ai_charger3.smx`、`ai_jockey_2.smx`：判断"生还者是否在看着自己"时，先对生还者视线做平滑，进入和退出用不同阈值（退出多 8°），并要求结论连续保持 0.1 秒才切换。生还者鼠标轻微抖动不会再让 Jockey 在骗推和直扑之间、Charger 在博弈和冲锋之间来回切。
- `ai_charger3.smx`：冲锋前的最后一跳如果被引擎拒绝（跳键按了但 0.15 秒后仍在地上），立刻放弃等待，不再原地站着发呆大半秒；当前速度已经够时不再为了落点精确而跳最后一跳减速；最后一跳失败时，离目标很近就回到博弈状态挥爪，不再退回接近状态反复循环。
- `ai_spitter_3.smx`：新增 `ai_spitter3_hold_for_control`（默认 1）。目标还能自由走动、且有控制类特感正扑向他时，Spitter 会先等对方控住再吐，最多等 2 秒；控手停滞、走开或目标已被控住时立刻吐。Spitter 血量低于一半、1.5 秒内挨过打、或 300 范围内有能自由行动的生还者时不会等。等待开始后会在可喷的地面帧继续检查，无需引擎再次按攻击。放行时若目标仍可见，会补按这一口，空中按过攻击的落地补吐也适用。
- `ai_boomer_3.smx`：喷吐开始时就建好目标队列，倒地和被控的人排在最前，其余按离当前视线的夹角从小到大排，已经被喷的人不进队列。新增 `ai_BoomerSprayTurnRate`（默认 4，单位度/帧），喷吐时按这个速度平滑转身依次扫过目标，对准后才进行命中判定。目标队列处理完后保持最后的扫喷视角，直到喷吐结束；设为 0 恢复直接对准。

### 2026年11月28日 Hunter 飞扑方向

- `ai_hunter_2.smx` 在地面起扑时，按目标的水平移动速度、高低差、服务器重力和 Hunter 当前耐力计算飞扑方向。`ai_hunter_intercept` 默认 `1`，设为 `0` 可恢复原来的方向逻辑。1.2 秒内求不到可行方向时，本次飞扑也使用原逻辑。
- 反解允许侧飞时，`ai_hunter_intercept_side` 控制瞄点向目标身侧偏移的最大距离，默认 `20` 个游戏单位。设为 `0` 会直接瞄准预测位置。

### 2026年11月28日 修正个人战斗统计、特感选靶和管理提示

- 枪械平衡统计 1.5.2 在难度或武器配置改变前先保存原配置的个人日表数据。回合表按 SteamID 合并同局断线重连前后的数据，再用整局开枪数决定是否写入该玩家的回合记录。玩家参与期间变化过的配置字段标为未知。
- 每枚命中的榴弹只计一次命中射击，切枪后爆炸也按原榴弹计数。跨配置飞行的榴弹，其个人日表命中和伤害归到发射时的配置。
- Smoker、Hunter 和 Charger 在追击或起扑前读取实际选定的目标。视线外重新选靶后，AI 行为与锁定记录一致。
- Boomer 扫喷会在对准后的最后一帧做命中补判。`sm_boomer_human_vomit_status` 的回复统一输出到控制台。
- `join` 只在 SteamID 真正通过校验后才停止超时检查并提示验证成功。
- Little Anti-Cheat 在开启本地日志时记录单一自瞄证据，并按 `lilac_cheat_warning` 向在线管理员发送对应语言的提示。

### 2026年11月30日 修正 Charger 最后一跳和特感读取目标

- `ai_charger3.smx`：最后一跳正常离地再落地时，不再被当成引擎拒跳而立刻放弃冲锋；只有起跳后从没离开过地面才算拒跳，正常落地仍保留原来的落地等待窗口。
- Smoker、Hunter、Charger 读取目标时，如果目标选择插件里暂时没有记录（生还者换队、真人接管 bot 等刚清掉记录时），改用 AI 自己记住的目标，不再整段跳过追击和起扑逻辑。
- Little Anti-Cheat：单一自瞄证据的管理员提示改为同一玩家 60 秒内只提醒一次，日志和数据库记录不变。
- 枪械平衡统计：跨过零点后，榴弹枪的个人日表数据按当天记录，不再记到上一次发射榴弹的日期；零点前发射、零点后命中的榴弹仍按发射日期记录。
- `ai_spitter_3.smx`：等待控手时改用新的目标接口读取各特感的目标，行为不变。
- `ai_boomer_3.smx`：扫喷队列里被挡住的倒地或被控目标排到所有能直接喷到的人之后，不再一开始就转向墙后的人空耗喷吐时间。
- `join.smx`（1.9.1）：玩家连接时立即提示"玩家 xxx 正在加入游戏"（原"正在爬进服务器"）；Steam 验证和管理员读取完成后，若该玩家是管理员，再提示一句"管理员 xxx 已经加入游戏"。只有 `c` 权限的 `ServerGuest` 组（以及同级的 `"10:c"`）不提示。提示支持中文、繁中、英文、日文、韩文、越南文。

### 2026年11月30日 木喷：AnneHappy 伤害提高到 17，两套配置放缓距离衰减

- 依据枪械平衡统计 11 月 24 日–12 月 1 日的数据（对应当前上线数值），持有时间 AnneHappy 约 936 小时、AnneHappyPlus 约 821 小时。两套配置里木喷换成铁喷的次数都远多于反向（AnneHappy 587 对 235，AnneHappyPlus 273 对 126）。AnneHappy 中木喷被换掉的次数与拾取次数之比为 1.25，是五把 T1 主武器中最高的。特感越多木喷用得越少，AnneHappyPlus 主力玩家只有约 4% 的持有时间拿木喷。
- 对满血特感的一枪击杀率：AnneHappy 木喷 0–160u 48%、160–300u 25%，铁喷 56%、35%。AnneHappyPlus 木喷伤害已是 17，0–160u 已超过铁喷（64% 对 62%），160–300u 仍落后（31% 对 38%）。中距离的差距主要来自距离衰减：同距离下两把喷子每颗弹丸的伤害比与按 `rangemod`（木喷 0.67、铁喷 0.79）算出的结果一致。把散布从 2.5 收紧到 2.2，估算在 160–300u 只能多命中约 1% 的弹丸，所以不改散布。
- `cfg/vote/weapon/AnneHappy.cfg`：木喷 `damage` 16 → 17，`rangemod` 0.67 → 0.72。估算对特感每枪平均伤害 0–160u 150 → 162、160–300u 128 → 140（铁喷 156、140）。Hunter 满血一枪击杀率 0–160u 63% → 约 71%、160–300u 32% → 约 43%（铁喷 69%、48%），对 Tank 交战 DPS 约 200 → 221（铁喷约 242）。
- `cfg/vote/weapon/AnneHappyPlus.cfg`：木喷 `rangemod` 0.67 → 0.72，伤害不变。估算 160–300u 每枪平均伤害 144 → 148（铁喷 151），Hunter 满血一枪击杀率 46% → 约 50%（铁喷 54%）。
- 弹丸数、散布、装填和 Tank 倍率不变；300u 以外木喷仍明显弱于铁喷。

### 2026年12月2日 旁观者记住自己选的观战对象

- 新增 `extend/l4d2_spec_target_memory.smx`（1.1.0，所有模式通过 `cfg/sharedplugins.cfg` 加载）：服务器为每个旁观者记住他自己选的生还者。
- 被观战的生还者死亡、闲置、被真人接管或离队，镜头被游戏自动切走时，不算换人；只有该生还者还活着时旁观者自己切走，才改记新的对象。对象死亡期间旁观者随意切换镜头，也不会改掉记住的人。
- 记住的生还者重新以活着的状态出现时（团灭重开、换图、电击、救援、闲置返回），镜头自动切回他，第一/第三人称保持不变；自由视角下不切换。换图后记忆保留，旁观者断线后清空；记住的是电脑生还者时按角色找回。
- 刚进旁观时，默认看的那名活着的生还者就作为初始记忆。可用 `l4d2_spec_target_memory_enable 0` 关闭。
- 切回时先让旁观者执行服务器端 `spec_player`，走游戏自己的观战对象检查和视野重置；没切过去才直接改观战目标。
- 新增 `l4d2_spec_target_memory_debug 1`：把每次换人的判断（新旧对象及当时状态、判成自己切还是自动切走）、观战模式变化和切回结果写入 `logs/l4d2_spec_target_memory.log`，切回后马上又被改走会标记为疑似被游戏改回，用于在测试服核对。

### 2026年12月2日 修复 Hunter 高飞

- `ai_hunter_2.smx`（2026-12-02）：11月30日加入的弹道反解（`ai_hunter_intercept`）没有受 `ai_hunter_vertical_angle`（默认 7°）限制，中远距离会算出 15°–23° 的高弧，Hunter 变成高飞。现在反解出的仰角超过 `ai_hunter_vertical_angle` 时放弃反解，改用原来的平扑和侧飞，仰角仍限制在 7° 以内；近距离仰角不超限时继续按目标移动算提前量。

### 2026年12月2日 修复 Charger 冲锋前来回切状态和 Boomer 扫喷失效

- `ai_charger3.smx`（1.0.1.19）：11月30日改成"速度够了就不跳最后一跳"后，Charger 会被直接退回接近状态；这时它离目标只有约 100 单位，接近状态马上又切回博弈和冲锋，几种状态每帧来回切，冲锋要拖好几帧才出手。现在速度够时留在冲锋状态继续跑近，进入冲锋距离就冲。"速度够了"也改成只看朝目标方向的速度，横移或后退时仍会正常跳最后一跳。
- `ai_boomer_3.smx`（3.0.11）：扫喷队列原来只在插件自己按喷吐键时才会被清空；Boomer 由游戏 AI 自己喷吐时，喷完队列不清，下一口喷吐既不会先对准目标，也不会依次扫过其他人。现在每次开始喷吐都重新建队列。
- Anne 三个药役模式（`annehappy`、`annehappy_hardcore`、`annehappy_shotgun`）启用 `l4d2_boomer_human_vomit.smx`，并设 `l4d2_boomer_human_vomit 1`。测试服上 AI Boomer 原来走引擎给 bot 的飞行粒子喷吐：正对生还者、距离 80–250、中间无遮挡也几乎喷不中，粒子在 0.15 秒内就消失了。改走真人喷吐的即时判定后，同样的站位能正常喷中。切换版本时由 `cfg/vote/Anne/unloadall.cfg` 卸载。

### 2026年12月3日 推进到 2026-12测试版

- 所有 Anne 模式的 `AnnePluginVersion` 改为 `2026-12测试版`，版本投票菜单里的最新版本标签改为"26-12月测试版"。`infected_control.smx` 版本号改为 2026-12-03.1，Nav 缓存版本同步改为 2026-12，换图后会重建一次缓存。
- 2026-11 本来就是测试版，这次直接替换，不提供 2026-11 回滚；2026-08 和 2026-07 回滚版不变。
- 数据库里 2026-11 版本的武器平衡统计（`weapon_balance_*`、`weapon_tank_fights`、`player_weapon_daily`）和地图记录（`timedmaps`、`timedmap_runs`、`map_runs` 及对应的 `map_run_players`）已清除，2026-12 的数据从零开始统计。个人战斗回合统计（`player_combat_rounds`）保留。

### 2026年12月4日 修复 Hunter 近距离平地仍会高扑

- `ai_hunter_2.smx`（2026-12-04）：12月2日的修复只限制了插件写入的起扑方向，没算上引擎起跳时额外加的一份 `z_lunge_up`。测试服实测，平地近距离时写入方向朝上约 11°，实际飞出去会到 23° 左右。现在目标不比 Hunter 高出 48 单位以上时，弹道反解只允许水平或朝下起扑，需要朝上才扑得到时就用原来的平扑。同一测试下，平地起扑实际仰角 18° 以上的次数从 106 次里 7 次降到 125 次里 1 次，和原来的平扑一致。目标在高处时仍可朝上扑，上限还是 `ai_hunter_vertical_angle`。


### 2026年12月4日 人数上限投票插件迁为全局常驻并完善控制台调用

- `slots_vote.smx`（1.1）：从 `optional/` 迁至插件根目录并由 `cfg/sharedplugins.cfg` 全局常驻加载，移除 12 个模式配置中的重复加载；新增十进制严格整数校验（拒绝夹带非数字或溢出的参数）、服务端控制台与 RCON（`client == 0`）执行结果回显、`sv_maxplayers` / `sv_visiblemaxplayers` 按需重查，以及未加载比赛配置时 `survivor_limit` 的空指针兜底。


### 2026年12月4日 修复特感选靶与技能联动缺陷及服务端插件问题

- `l4d_target_override.cfg` 与 `l4d_target_override.smx`：修复 `tank`、`smoker`、`hunter`、`jockey`、`charger` 因 `voms2` 误设为 `0` 导致被喷生还者被控制类特感避开的问题（现统一改为 `1`）；调整 `smoker`、`hunter` 与 `charger` 的目标顺序，让 `order 12`（正在扶人）不再被普通目标屏蔽，并禁止 Charger 优先锁定已被控生还者；当自定义配置关闭 `voms2` 且全队均中胆汁时，兜底回退忽略胆汁限制并继续保留安全屋、倒地、防叠控和单人锁定上限。
- `ai_hunter_2.smx`（2026-12-04.1）与 `ai_target_velocity.inc`：弹道反解与平扑改为读取动态难度实际调节的 `hunter_pounce_air_speed`（700–900），不再误用 `z_lunge_power`（600）抹平各难度空速差异；平地与缓坡优先使用 0° 纯水平窗口反解并补充回退平扑的水平速度提前量，修复 `canSide` 逻辑或短路导致近距直扑门限失效、无视野起扑 ConVar 旧拼写 `ai_hunter_no_sign_pounce_range` 失效及重生目标未清零的问题；平滑速度采样按客户端 `userid` 隔离并在单窗超距瞬移时重置。
- `ai_boomer_3.smx`（3.0.12）：改用实体原生 `m_itTimer` 判断生还者胆汁状态，根治 Boomer 死亡爆炸溅射或内鬼喷吐后状态卡死并永久跳过该生还者的问题；在启用 `l4d2_boomer_human_vomit` 时跳过旧版粒子重力抬仰角补偿与 `-5°` 仰角钳制、直瞄躯干中心并对齐 `z_vomit_maxdamagedist` 扫描范围；统一接入 `l4d_target_override` 选靶账本，清理裸槽位定时器串号、阵亡清定时器、数组初始化及悬崖射线起点漏赋值问题。
- `ai_charger3.smx`（1.0.1.20）：修复 `state_charging.inc` 中最后一跳离地标记 `m_bFinalBhopAirborne` 位于 `!isOnGround` 提前返回之后的死代码问题；修正近战博弈背后墙体/坠落检测方向反转 180° 的错误，改成沿 Charger 实际冲锋方向检测，并过滤已禁用或非正伤害的 `trigger_hurt`。
- `ai_spitter_3.smx`（3.0.12）、`ai_jockey_2.smx`（2026.12.04）与 `infected_control.smx`：`ai_spitter_3` 无人被控时交还 `l4d_target_override` 选靶权、控人选择改为实时计算，并将 `m_carryAttacker` 携行冲锋期与真人内鬼控手纳入等待控手逻辑而不提前在半路吐酸；`ai_jockey_2` 接入 `AnneTarget_GetVictimOrDefault` 并适配 `versus_coop_mode` 模式判定；`infected_control` 移除失效的 `ai_smoker_new` 库名守卫使 Smoker 冷却防重传重新生效，同步低压辅助口径，并将 `anne_ai_version.inc` 版本阈值更新到 `202612`。
- 新增 `extend/anne_team_preset.smx` 并修复扩展与通用插件问题：补全 `anne_team_preset` 同模式指定 `[map]` 切图、`allcharger`/`hunters`/`alone`/`coop`/`mutation4` 特感人数设置、缺失地图拦截与安全定时器生命周期管理；`sbpp_main.smx` 加载有效管理员身份集合以防历史过期记录误删同一玩家的现行管理员权限并修正缓冲区长度；`l4d2_weapon_spawn_variety.smx` 修复延迟决议刷新点在下半场误标记保留而跳过 MP5 降权与上下半场同步的问题。


### 2026年12月5日 按观战目标接管生还者 Bot，管理员开局角色互换与换模并入 join

- `join.smx`（1.9.4）：旁观玩家输入 `!join` 时优先接管正在观看的可用生还者 Bot，否则从可用 Bot 中随机选择；其他玩家闲置占用的 Bot、死亡和待踢的 Bot 不参与选择。
- 生还者模型管理并入 `join.smx` 并移除 `duoren/survivor_chat_select.smx`，同时取消公开选模菜单、角色名与单字母换模指令，以及出生时自动恢复个人换模偏好。
- 每回合第一名生还者离开起始区域前，管理员可通过 `!c` 打开角色管理菜单，或直接用 `!swapchar` 与符合条件的普通玩家及免疫等级更低的管理员互换角色（选中时二次校验；任一方被控、受击起身、倒地、挂边或等待 `!away` 切换时禁止互换），也可在启用模型选择时通过 `!c`、`!csc` 或管理员菜单更换一、二代生还者外观；换模复用原装备实体并保留弹匣、备弹与原角色编号（`m_survivorCharacter`），互换角色保留被接管角色的模型与编号，防止破坏按角色槽运行的复活与计分逻辑。
- 按 `userid` 去重管理员入服广播，避免过关换图重复提示，并修正进服前 5 秒内未验证拦截后的状态标记。

### 2026年12月5日 修复 Hunter 无视野起扑范围失效与高扑被压平

- `ai_hunter_2.smx`（2026-12-05）：修复 12-04 兼容旧名 `ai_hunter_no_sign_pounce_range` 时用 `IsNullString` 判断空字符串导致永远读取空的旧名、`ai_hunter_no_sight_pounce_range`（各模式 `800,0`）失效并使无视野起扑不限距离的问题；撤销 12-04 新增的非侧飞起扑 `ai_hunter_vertical_angle` 仰角限制，恢复高差超过 `ai_hunter_high_pounce` 的目标与近距直扑使用原生起扑方向，修复 Hunter 扑不上高处目标的问题。

### 2026年12月6日 回退 Hunter 飞扑初速至引擎原生 z_lunge_power

- `ai_hunter_2.smx`（2026-12-06）：回退 12-04 将起扑初速改为读取 `hunter_pounce_air_speed`（700–900）的改动，重新统一使用引擎 `CLunge::ActivateAbility` 实际采用的 `z_lunge_power`（默认 600）计算弹道反解、提前量并写入 `m_queuedLunge`，修复全难度下 Hunter 飞扑速度异常加快的问题。

### 2026年12月6日 移除 Boomer 脚本强制刷胆汁并修复扫喷状态机与 Charger 冷却提前重置

- `ai_boomer_3.smx`（3.0.13）：彻底移除所有通过脚本调用 `L4D_CTerrorPlayer_OnVomitedUpon` 强制给生还者刷胆汁状态的路径（`ai_BoomerForceBile`、`ai_BoomerDegreeForceBile` 仅保留作兼容空开关，默认 `0`），命中判定完全交给引擎原生 / `l4d2_boomer_human_vomit` 真人喷吐逻辑；扫喷队列严格绑定 `m_isSpraying` 起止边沿与引擎 `m_nextActivationTimer` 冷却，修复引擎自喷结束后非喷吐期残留队列接管视角、被推打断覆盖 15 秒自然冷却以及爆炸/延迟命中重建队列的问题；将 `ai_BoomerSprayTurnRate` 改为按秒步进（默认 `120°/s`，独立于服务器 tickrate，并在 `dynamic_ai_difficulty.cfg` 按难度 1–6 分档为 `90–220°/s`），同时将极限/音理档的 `z_vomit_maxdamagedist` 由 `500` 收紧至 `350` / `400`，并把动态难度与 `hard_off.cfg` / `hard_on.cfg` 中的 `ai_BoomerDegreeForceBile` 统一置 `0`。
- `ai_charger3.smx`（1.0.1.21）：修复 `setChargerAbilityCooldown` 在自然冷却剩余 ≤1 秒时误将其标记为人为延迟并提前重置 `m_timestamp` 起冲的缺陷；新增 `m_flChargeDelayedUntil` 校核、`ability_use`（`ability_charge`）与原生运动态同步清标、以及 `AiCharger::init()` 完整复位，防止自然冷却被人为延迟标记掩盖；同时修复 `StateCharging` 计算 `commitDist` 失败清除按键后漏返回 `Plugin_Changed` 与退出状态误清延迟标记的问题。

### 2026年12月6日 修复反复进退握手阶段断连触发 CBaseClient::ClientPrintf 空指针崩服

- 新增 `fixes/l4d2_clientprintf_disconnect_fix.smx`（`addons/sourcemod/scripting/fixes/l4d2_clientprintf_disconnect_fix.sp`、`addons/sourcemod/gamedata/l4d2_clientprintf_disconnect_fix.txt`，并在 `cfg/generalfixes.cfg` 加载）：在 `engine_srv.so!CBaseClient::ClientPrintf` 解引用 `m_NetChannel` 前加入空指针保护，并在 `CGameServer::RemoveClientFromGame` 中将 `pClient->IsSpawned()`（`m_nSignonState > 2`）改为 `pClient->IsConnected()`（`m_nSignonState > 1`），修复客户端在 `SIGNONSTATE_CONNECTED` 阶段断连或同端重连跳过 `ClientDisconnect` 导致 SourceMod 槽位状态残留、后续复用的特感 Bot 被误判为真人并在 `sendtable.ext.so` 调用 `ClientPrintf` 时触发 `SIGSEGV` 崩服的问题。

### 2026年12月6日 特感刷点与 anne_spawn_accel 引擎级优化

- `infected_control.smx`（2026-12-06.1）与 `anne_spawn_accel`（1.6.0，`addons/sourcemod/gamedata/anne_spawn_accel.games.txt`、`addons/sourcemod/extensions/anne_spawn_accel.ext.2.l4d2.{so,dll}`）：
  - 新增 `CNavArea::CompleteSurvivorVisibility`（偏移 `126`）与 `AnneSpawn_IsAreaCompletelyVisible`（结合生还者 `CTerrorPlayer::m_fog` 及 `m_PlayerFog.m_hCtrl -> CFogController` 双路径雾距保护），在采样随机点与消耗昂贵预算前 O(1) 剪枝整块完全暴露的 Nav 区域，并通过 `inf_spawn_accel_area_complete_vis`（默认 `1`）提供热开关。
  - 新增 `AnneSpawn_TestPointSafetyEx` 与 SourcePawn 回退 `Visibility_TestPointSafetyEx`，复刻引擎 `DropToGround` 单次向下 `36u` `MASK_ZOMBIESOLID` Hull 扫描同时判定卡体/悬空并返回精确 `landingPos`，消除多高度冗余落点探测，同时拦截穿透单面地形 displacement 落入地图底板（如 `c14m1_junkyard` 触发 `c14_kill_cheaters`）及头部浸没深水/毒液（`CONTENTS_WATER | CONTENTS_SLIME`）的异常落点；垂直落差在 `24u–36u` 时自动清空旧 `navArea` 并复核落点最小距离与分散度，避免跨层 Nav PVS 误短路。
  - 对齐引擎真实碰撞与视线掩码：卡体检测改用 `MASK_ZOMBIESOLID` 并同时过滤不挡 AI 特感的 `env_physics_blocker` / `env_player_blocker`；视线检查改以 `modifiers=0x7` 调用 `IsVisibleToPlayer` 检查头/胸，肩部射线改用 `MASK_L4D_VISION`（修复原掩码穿透灌木树叶的问题）并在 C++ 与 SourcePawn 两侧统一启用双路径生还者雾距短路。
  - 候选快照输出跳过 `NAV_MESH_CROUCH | NAV_MESH_JUMP | NAV_TANK_ONLY | NAV_MOB_ONLY` 区域但保留其图边作寻路中转，`IsValidFlags` 同步拒绝 `TERROR_NAV_PLAYER_START`。
  - 复用候选构建期已算出的单目标/团队反向可达性层写入 `g_ReachabilityCache`（容量 8→16，并在 `AnneSpawn_NavGraphCollectRange` 按需惰性构建排序索引避免空返回），并将 C++/SP 路径缓存升级为精确单调上下界 `[maxFailedLength, minPassedLength]`（限制 `maxPathLength > 0` 并保持 1s blocker epoch 刷新），同时在 `PathPenalty_NoBuildFromStart` 优先走 `L4D2Direct_GetTerrorNavArea` 网格直查；保留旧版 `AnneSpawn_TestPointSafety` 与 `inf_spawn_accel_native_safety 0` 兼容路径。

### 2026年12月6日 修复 AI Smoker 拉人结束后原地不动的问题

- `ai_smoker3.smx`（1.0.1.6）：
  - 修复拉人结束/断舌（`tongue_pull_stopped` 与 `tongue_release`）后 `BOT_CMD_MOVE` 原地罚站问题：不再在收舌掉落定身（`m_tongueState == 4`）或被推硬直期间过早发移动命令；选点改为按多方向搜索并通过 `L4D2_NavAreaBuildPath` 校验路径可达性且以 `modifiers=0x7`（忽略 FOV/光照/遮蔽位）优先寻找视野外掩体；在 `OnPlayerRunCmd` 中为 `BOT_CMD_MOVE` 增加到达（≤72u）、停滞（0.8s 位移不足 48u）、上梯、超时（3.5s）与冷却结束看门狗，及时执行 `BOT_CMD_RESET` 并预留 0.12s NextBot `Behavior::Update` 消化窗口防止同帧 `RESET`/`MOVE` 竞态，同时在已重新进入主动吐舌时只清本地跟踪态不打断当前行为栈。
  - 新增默认逃跑模式下的暴露停滞兜底：Smoker 在无技能冷却期间若暴露于生还者视野且持续不动 ≥0.9 秒，会优先向可达掩体撤离，若无路可退则短时逼近最近可动生还者并主动对准挥爪（`IN_ATTACK2`，近身视线判定使用 `modifiers=0x7` 忽略朝向 FOV 限制并收紧到点重追阈值至 40u/48u），避免原地罚站。
  - 修复 `ai_smoker3_anti_retreat 1` 无技能追击失效与卡死问题：移除在 `actions.ext` 回调栈内同步调用 `L4D2_CommandABot` 以及依赖无法捕获的 `BehaviorMoveTo` 钩子，改为在 `OnPlayerRunCmd` 统一维护追击目标（拉人结束后直接进入追击而非先撤离）、近身补发挥爪并在冷却就绪时立即 `BOT_CMD_RESET` 退出 `SmokerRetreatToCover`。
  - 修复逃跑连跳反向瞬移：`checkeEnableBhop` 仅在确实朝目标逼近时按目标方向替换前向速度与做空中追人修正，撤离或背离目标时沿自身速度方向加速；同时将 `SmokerTongueVictim` / `SmokerRetreatToCover` 的拉人判定改为读取 `m_tongueVictim` 与 `m_tongueState`（不再硬编码序列 30/31），并补全死亡、断线、回合开始与幽灵态复活时的状态清理。

### 2026年12月7日 Phase 1 插件去重、Fix 线与 AI 线高危 Bug 修复

- 跨目录 `fixes/` 优先去重与死文件清理：
  - `optional/AnneHappy/server.smx` 移除整段复制自 `fixes/bequiet.smx` 的静音与旁观队聊监听逻辑（统一由 `fixes/bequiet.smx` 负责），并修复 `fixes/bequiet.smx` `while (i <= 65)` 越界为 `while (i <= MaxClients)`。
  - `fixes/l4d2_boomer_shenanigans.smx` 修复推击 Boomer 冷却边界（仅在未吐过或剩余冷却 `< 1.0s` 时补足至 `gametime + 1.0`，不再缩短正常吐后 30s 冷却）并加强 `m_customAbility` 校验；`optional/l4d2_m2_control_eq.smx` 移除重复的 Boomer 推击封吐分支与 `l4d2_m2_boomer_block_vomit_delay`。
  - `optional/AnneHappy/l4d_air_abilities_patch.smx` 与 `addons/sourcemod/gamedata/l4d2_air_data.txt` 移除与 `fixes/l4d2_unscope_fix.smx` 重复的 `"zoom"` 补丁及 `CTerrorGun::ShouldUnzoom` 签名（保留 `"charger"` 与全部 Neri 空中特感补丁）。
  - `cfg/cfgogl/{annehappy,annehappy_hardcore,annehappy_shotgun,alone,hunters}/shared_cvars.cfg` 将 `confogl_block_punch_rock` 设为 `0`（避免与 `l4d2_tank_attack_control.smx` 重复拦截）；`fixes/l4d2_null_cusercmd_fix.smx` 修复 `GameData` 句柄泄漏并在 `cfg/generalfixes.cfg` 正式加载；删除无活跃引用的死文件 `fixes/l4d2_jockey_unteleport.{sp,smx}`、`fixes/l4d2_shove_fix.{sp,smx}` 及 `gamedata/l4d_unrestrict_panic_battlefield.txt`。
- Fix / Duoren 插件高危 Bug 修复：
  - `optional/l4d2_godframes_control_merge.smx`：修复 Tank 石头误按 `iWeapon == 52` 判断的问题（改为校验 `tank_rock` 类名），删除恒假死代码，限制仅人类生还者友伤推进 `g_iCurrentUndo` 环形缓冲，补齐 `StupidGuiltyBotDelay` / `ChargerCarryFFDelay` 定时器句柄回收，将 `SDKHook_OnTakeDamage` / `TraceAttack` 改为仅对生还者动态挂卸（含切图与 Late Load 清理）并缓存全部 24 个 ConVar。
  - `fixes/l4d2_shadow_removal.smx`（1.2）：改用 `EntityLump` 在 `OnMapInit` 设置或追加 `shadow_control`（`disableallshadows="1"`，兼容 Late Load `DispatchSpawn`），根除未 spawn 实体泄漏与回合重启失效。
  - `fixes/l4d2_ellis_hunter_bandaid_fix.smx`（1.4）：在倒地、挂边、死亡、换队、断连、换人、再被控、硬直、回合开始、卸载与 1.0s 超时全路径补齐 `AnimHookDisable` 与 `SDKUnhook`，堵死 AnimHook 永久泄漏。
  - `duoren/` 与其他小修：`duoren/Charger_Collision_patch.smx` 补齐 Late Load 挂钩、跨图状态重置与 `OnPluginEnd` 卸载；`duoren/l4d2_character_manager.smx` 移除 100Hz `OnGameFrame` 改为事件驱动更新模型追踪并修复 `NextFrame` 越界顺序；`duoren/IsReachable_Detour.smx` 关闭 `DEBUG` 日志；`duoren/Witch_Double_Startle_Fix.smx`（1.1）改为 `witch_harasser_set` 按需挂卸 `SDKHook_Think`；同步修复 `fixes/l4d2_car_alarm_hittable_fix.smx`（改传 `EntRef` + `TIMER_FLAG_NO_MAPCHANGE`）、`fixes/l4d2_rock_trace_unblock.smx`（监听 `z_difficulty` 变更）、`optional/temphealthfix.smx` 与 `fixes/l4d_votepoll_fix.smx`（补齐 `client` 有效性校验）以及 `fixes/l4d2_jockey_hitbox_fix.smx`（`PostThink` 挂钩去重、跨图/换人清理与角色映射边界校验）。
- AI 线高危 Bug 修复与配置清理：
  - `ai_jockey_2.smx`：修复梯子位运算误判（`== MOVETYPE_LADDER`）、骗推解冻错设 `MOVETYPE_CUSTOM` 改为 `MOVETYPE_WALK`（根治永久瘫痪）及 `ExplodeString` 数组越界。
  - `ai_smoker3.smx`（保留既有 1.0.1.6 修复并叠加）：修复地面 `nextTickPosCheck` 失败时误落入空中限速/转向分支的问题，修正 `IN_LEFT`/`IN_RIGHT` 为 `IN_MOVELEFT`/`IN_MOVERIGHT`，并将 `sndHookSmokerWarn` 改为随 `ai_smoker3_stop_warn_snd` 动态挂卸。
  - `ai_hunter_2.smx`：入口补齐 `m_isGhost`、控人与硬直过滤，将梯子禁跳/蹲/扑提前至入口并移除无用的 `m_queuedLunge` 读取。
  - `ai_boomer_3.smx`：喷吐前增加带 0.05s 缓存的主目标直视校验防贴墙空喷，近战判定将廉价布尔条件提前至 `L4D2_IsVisibleToPlayer` 之前，并修复梯子位运算误判（`== MOVETYPE_LADDER`）。
  - `ai_charger3.smx`：修复 `L4D2_IsVisibleToPlayer` 误传 `TEAM_SURVIVOR` 作 `flags`（改为 `0`），起冲 `TeleportEntity` 同步写回 usercmd `ang` 防止当帧朝向被覆写。
  - `l4d_infected_movement.smx`：死亡与断连时清理 `g_fTime` 防槽位复用漏钩，修复 `Event_Use` 的 `1 << 99` 位移回卷，并将 Smoker 恢复速度由 `tongue_victim_max_speed` 修正为 `z_gas_speed`。
  - `l4d2_Anne_stuck_tank_teleport.smx`：按活体 Tank 准确维护 `g_iTanksCount`（修复首克跑男惩罚 3s 自毁），修复卡点传送找点循环复用 `s[3]` 错测最后一名生还者的 Bug，并将全局 `g_bSuccessTeleport` 改为按 Tank 追踪与全生命周期定时器句柄回收。
  - `annehappy_dynamic_ai_difficulty.smx`、`configs/AnneHappy/dynamic_ai_difficulty.cfg`、`cfg/vote/hard_on.cfg` 与 `text.smx`：难度配置改为启动/重载解析缓存并按 diff 仅写入变更 ConVar（消除切档冗余广播与插件抖动，保留 `sm_aidiff_reload`）；移除 `level2` 重复键 `smoker_tongue_delay "1.5"` 与全 6 档无效 `hunter_pounce_air_speed`（保留 `level6 ai_ChargerAimOffset "180"`）；清理 `cfg/vote/hard_on.cfg` 4 个死 CVar 及 `text.sp` 的 `ai_TankSneakTime` 残留查询。

### 2026年12月7日 Phase 2 纯 SP 热路径降耗、Hook 级联止血与高级人机按需动态加载

- 关闭默认刷特性能写盘：
  - `optional/AnneHappy/infected_control.smx`：将 `inf_spawn_perf_stats` 默认值由 `1` 改为 `0`（仅排查时热切 `sm_cvar inf_spawn_perf_stats 1` 与 `sm_spawnperf` 开启），关闭态彻底跳过 `LogToFile`、统计打印、波次报告与距离统计遍历，同时保持 `OnMapEnd` 无条件执行 `Visibility_ClearEyeSnapshot()`；同步更新 `scripts/check_infected_wave_timing.py` 默认值校验。
- Fix / Duoren 核心热路径与动态 Detour 降耗：
  - `fixes/l4d2_lagcomp_manager.smx`：完整保留 `AddAdditionalEntity` 近战砍石回溯与 `tank_rock` 延迟补偿，将 `CTerrorPlayer::WantsLagCompensationOnEntity` Post Detour 改为依据 `FunctionCount > 0` 动态启停（无订阅时零空转）。
  - `fixes/command_buffer.smx`：移除 `InsertCommand` Pre Detour 及全局 8KB 预拷贝缓冲，仅在 `InsertCommandPost` 实际缓冲区溢出（`!bSuccess`）时按需读取 `pArgS` 执行分批补偿。
  - `fixes/smoker_anim_fix.smx`（2.0）：废除全服常驻 `CTerrorPlayer::SelectWeightedSequence` Detour、运行时写盘 gamedata 与临时 `prop_dynamic`，改用 `left4dhooks` `AnimHookEnable/Disable` 与 `L4D2Direct_DoAnimationEvent` 仅在 AI Smoker 吐舌窗口期单客户端按需挂卸（含 `OnMapEnd` 显式摘钩触发 Detour 卸载）。
  - `duoren/Defib_Fix.smx`（2.1.0）：将常驻 `CTerrorPlayer::GetPlayerByCharacter` Detour 改为仅在 `CItemDefibrillator::OnActionComplete` Pre..Post 窗口期配合深度计数动态启停，并补齐 `g_iDeathModelOwner` 边界保护与 `OnMapEnd`/`OnPluginEnd` 复位。
  - `fixes/l4d2_fullupdate_fix.smx`（1.1）、`fixes/l4d2_jockey_jumpcap_patch.smx`（1.7）、`fixes/l4d2_ai_damagefix.smx`（1.2）、`fixes/l4d2_scripted_tank_stage_fix.smx`、`fixes/l4d2_incap_fire_fix.smx`（1.2.0）、`fixes/firebulletsfix.smx`、`optional/fix_pill_pass.smx`（1.2）、`fixes/lfd_both_fixSG552.smx`（2.2）、`fixes/l4d2_clipsize_reload_fix.smx`（1.1）及 `optional/AnneHappy/l4d_rock_lagcomp.smx`（2.3.0-anne）：分别完成仅生还者/真人 Jockey/存活 AI Hunter & Charger 动态挂卸、以 `RequestFrame` 短链替代常驻 100Hz `OnGameFrame`、倒地 `PreThink` 网络标脏限频（100Hz→~3Hz）、Team 2 过滤（完整保留 `firebulletsfix` 原开火语义与 `lfd_both_fixSG552` 原关镜语义）、武器持有与改弹匣白名单缓存，以及 `l4d_rock_lagcomp` 的 `g_bTrackedRock` O(1) 过滤、`BLOCK_RENDER_STATE` 渲染去重与武器属性缓存。
- `extend/l4d2_sb_fix.smx` 投票按需动态化与重构、`extend/anne_entity_cleaner.smx` 实体追踪轻量化：
  - 从 `cfg/cfgogl/{annehappy,coop,mutation4}/shared_plugins.cfg` 移除 `extend/l4d2_sb_fix.smx` 默认常驻加载，改为投票配置（`addons/sourcemod/configs/{annehappy,coop,multiplayermode}.txt`）调用新增 `cfg/vote/sb_fix_on.cfg` / `sb_fix_off.cfg`（带 `sm plugins load_unlock`/`load_lock` 包装）按需动态加载与卸载，并将 `cfg/sourcemod/l4d2_sb_fix.cfg` 与源码 `sb_fix_enabled` 默认值设为 `1`。重构 `extend/l4d2_sb_fix.smx`（1.10）：`SDKHook_WeaponSwitch` 仅对 Team 2 生还者 Bot 动态挂卸，索敌节流至 ~13.3Hz 并采用紧凑实体数组 + 平方距离预筛再调射线，`LeftStartArea()` 改用 `GetPlayerResourceEntity()`，并修复 6 处实锤缺陷（`OnPlayerRunCmd` `ret` 覆盖、武器类名前缀、`self_pos`/`AW_Classname` 残留、无主武器误切 `main_weapon`、`<= 2048` 越界及站立/倒地缓存串用）。
  - `extend/anne_entity_cleaner.smx`（1.1.0）：在 `OnEntityCreated` 对 `beam_spotlight`（`l4d_random_beam_item`）按需登记入紧凑追踪数组（含 Late Load 扫描与 `OnEntityDestroyed` O(1) 移除），消除每 2s 全图 `O(2048)` 扫描；`Timer_Check` 空闲态早退，武器 `SDKHook` 改仅 Team 2 生还者动态挂卸，`Event_Death` 改 `EventHookMode_Post` 并合并单次文件句柄批量写日志。
- 14 个外围插件 Hook 级联止血与 4 个纯生还 SDKHook 动态挂卸：
  - `extend/l4d_random_beam_item.smx`（`OnEntityCreated` 物品类名前缀白名单 + Team 2 动态 `WeaponEquipPost`）、`extend/server_name.smx`、`extend/l4d2_scripted_hud.smx`、`extend/l4d2_damage_show.smx`（过滤假人并合并同帧排帧）、`extend/lilac.smx`、`optional/specrates.smx`（过滤假人并改传 `userid`）、`extend/l4d2_door_lock.smx`、`optional/l4d2_tank_props_glow.smx`（跳过假人 `SetTransmit` 与无发光切队排帧，完整保留 AI Tank 铁器发光）、`extend/rpg.smx`、`extend/SpecListener.smx`、`optional/l4d_tank_control_eq.smx`、`extend/veterans.smx`、`confoglcompmod.smx` 与 `l4d2lib.smx`（仅 Team 2 变动重建索引）均补齐 `IsFakeClient`/非生还早退。
  - `optional/l4d2_pickup.smx`、`extend/l4d2_item_hint.smx`、`optional/l4d_return_thrown_items.smx` 将纯生还武器 SDKHook 改为仅 Team 2 动态挂卸，`extend/rygive.smx` 将 `SDKHook_OnTakeDamage` 改为仅在开启 `g_bGodMode` 时按需挂卸（全部具备 `OnMapEnd` + `OnClientDisconnect` + `OnPluginEnd` + Late Load 闭环）。

### 2026年12月7日 Phase 3 刷特器内部降载、单帧创建限流与 AI 热路径深度优化

- `optional/AnneHappy/infected_control.smx` 与 `cfg/cfgogl/annehappy/shared_settings.cfg`：
  - 新增单帧刷特上限 `inf_max_spawns_per_frame`（默认 `1`，范围 `1..8`），将每帧 8 次找位切片（`inf_spawn_attempts_per_frame`）与单帧实际调用 `L4D2_SpawnSpecial` 成功刷出只数解耦，在不破坏波次定时契约与找位收敛速度的前提下大幅压降单帧引擎创建尖峰；同步在 `scripts/check_infected_wave_timing.py` 补齐默认值与解耦限流断言。
  - 消除刷特热路径确定性重复计算：合并 `Timer_TeleportTick` / `CanBeTeleport` / `AntiBait_IsFastTeleportActive` 重复的最近生还者距离与最高进度查询；按 `GetGameTickCount()` 为 `SpawnSearch_BuildFrameContext` 建立共享+目标两级帧缓存并在刷特提交与生还者状态事件中失效；在 `Visibility_RefreshHurtTriggers` 预缓存无 parent 且 `MOVETYPE_NONE` 的静态 `trigger_hurt` / `trigger_hurt_ghost` 世界坐标 AABB（动态/挂 parent 触发器回退实时读 EntProp）；将 `CleanupLastSpawns` 收敛为每帧最多 1 次；`SpawnScore_GetDropQuality` 直接复用 `Visibility_TestPointSafetyEx` 已解析的 `landingPos` 消除 Smoker/Hunter 额外向下射线与 Nav 查询；将 `nav_cache` 的 `StringMap` + `IntToString` 替换为零分配开放定址整数哈希表（`ArrayList(2)`，O(1) 查表）。
  - 审计确认 `extensions/anne_spawn_accel` 的 `AnneSpawn_TestPointSafetyEx` 与 SourcePawn 口径等价且具备安全回退后，在 `cfg/cfgogl/annehappy/shared_settings.cfg` 显式灰度启用 `confogl_addcvar inf_spawn_accel_native_safety 1`（保留源码默认 `0` 支持热切秒回退）。
- 6 个核心特感 AI 100Hz 热路径优化：
  - `optional/AnneHappy/ai_charger3.smx`：4 态分发由 `Call_StartFunction` 反射改为零开销 `switch` 直接分发并移除 5 个未调用虚函数 SDKCall；删除同帧重复 `HasPotentialGap` 与双倍 `isAnySurvivorWatchingCharger`；近战博弈地面移动改用 2-Trace 短距检测 + `0.08s` 方向感知缓存及 `0.08s` 更优目标节流；`m_timestamp` 憋冲续期仅在剩余 `< 0.3s` 时写回减少网络标脏；去重 `_TraceWallFilter` 的 `GetEntityClassname` 并补齐 `OnClientDisconnect`/`OnMapEnd`/`round_start` 清理。
  - `optional/AnneHappy/ai_tank3.smx`：路径快照接入 `AnneNextBot_OnTankPathSnapshotUpdated` 事件驱动解析（中间帧零 Native 增量更新距离 + `0.15s` 安全兜底轮询）；开图缓存地图 `func_simpleladder` AABB 与法线淘汰 100Hz 全图遍历；合并 `Movement_IsDropHopSafe` 双重 Trace 并收敛抛物线扫掠至 `<= 4` 步；将单帧最多 11 步同步二分 A* 估距改为跨帧 2 步/tick 增量状态机（不跨帧持有 NavArea 指针）；废除 `0.5s` 投石轮询 Timer，改用 `L4D_TankRock_OnRelease_Post` + `CThrow::m_throwTimer` + 动画序列精确帧级收尾（保护同帧 `rockAimUser` 不被提前清零），并在 `OnMapEnd` 显式 `AnimHookDisable`。
  - `optional/AnneHappy/ai_boomer_3.smx`：删除与 `AIPathMovement_IsJumpRouteSafe` 重叠的 `Dont_HitWall_Or_Fall`（消除原地干跳并统一保留撞墙/坠崖防护），主目标回退改为延迟求值并补齐状态重置。
  - `optional/AnneHappy/ai_smoker3.smx`（完整保留 1.0.1.6 既有改动）：`nextTickPosCheck` 缩回标准 `32×32` 玩家 Hull（`{-16,-16,10}`..`{16,16,72}`）与合理前探距离并加 `0.18s` 失败冷却；`L4D2_IsVisibleToPlayer` 节流至 `0.08s`（近身 `0.05s`）缓存；`findRetreatDestination` 拆分为跨帧切片状态机（6 方向采样/帧、1 次 A*/帧命中即早停），并补齐全生命周期清理。
  - `optional/AnneHappy/ai_spitter_3.smx`：`getTargetByPriority` 在 `l4d_target_override` 在场时跳过 `ArrayList` 与全员 `L4D2Direct_GetFlowDistance`（无账本时改零分配遍历）；`spitHoldShouldSuppress` 全分支统一 `0.1s` 节流并由控人/倒地/受伤/死亡/断连事件即时失效；修正空中抑痰误清 `AIPathMovement_Reset`。
  - `optional/AnneHappy/ai_jockey_2.smx`：`GetJockeyTarget` 先查 `AnneTarget_GetVictim` 仅失效时延迟求值 `GetClosestMobileSurvivorFast`；`ai_JockeyAllowInterControl` 关闭时 `L4D2_OnChooseVictim` 首行零 Native 早退，并补齐生命周期重置。
- 4 个辅助 AI 插件 100Hz 降载与单帧尖峰消除：
  - `optional/AnneHappy/l4d2_ai_ladder_boost.smx`：废除 Tank 100Hz `PostThinkPost` 的 `AnimGetActivity` + 双 `StringMap` 查询，改为 `lastSeq` 缓存 + 精确整数序列区间（`16..19` / `20..23`），缓存 ConVar 与一次性属性探测，射线改平方距离与无 Handle 分配版本。
  - `optional/AnneHappy/l4d_air_abilities_patch.smx`：缓存 `CTongue::m_tongueState` 偏移与每 client `m_customAbility` 引用/NetClass，消除 100Hz `OnPlayerRunCmd` 中的 `HasEntProp`。
  - `optional/AnneHappy/l4d_infected_movement.smx`：改用 `left4dhooks` 的 `L4D_OnGetRunTopSpeed`（`Plugin_Handled` 覆写 `retVal`，空闲态 O(1) 零 Native 早退）取代 300Hz 3×Think 覆写，保持全职业速度/恢复等价并完备清理状态。
  - `optional/AnneHappy/l4d2_Anne_stuck_tank_teleport.smx`：废除单帧 144~336 候选点同步 Trace+A* 暴搜，改为可选接入 `anne_spawn_accel` 原生接口（`AnneSpawn_SetSurvivorSnapshot`/`IsAreaCompletelyVisible`/`TestPointSafetyEx`/`PathExists`，无扩展自动回退）+ 跨帧切片状态机（全服共享 `SEARCH_CANDIDATES_PER_FRAME=10`），统一使用 `IsAliveSurvivor` 避免阵亡生还者污染共享快照，并在 `OnMapEnd`/`OnClientDisconnect` 完备清理切片状态、NavArea 快照与 `NO_MAPCHANGE` 定时器句柄引用；同步更新 `scripts/check_tank_turning.py`、`scripts/check_ai_landing_path.py` 与 `scripts/test_astt_timer_lifecycle.py` 强化断言。

### 2026年12月7日 Phase 4 共享 AI 黑板、选靶单点化、配置统一与各职业 AI 战术补强

- 新建共享 AI 黑板并统一全系列模式加载顺序：
  - 新增 `optional/AnneHappy/anne_ai_blackboard.smx`、`scripting/include/anne_ai_blackboard.inc` 及 `gamedata/anne_ai_blackboard.txt`，并在 7 个药役系列模式（`annehappy`、`annehappy_hardcore`、`annehappy_shotgun`、`alone`、`hunters`、`witchparty`、`allcharger`）的 `confogl_plugins.cfg` 中于 `l4d_target_override.smx` 与全部 `ai_*.smx` 之前加载。
  - 集中以 O(S) 20Hz 采样生还者速度 EMA（含超速瞬移过滤与预测钳制）与 3D 视线方向 EMA + 16 槽环形防抖历史，淘汰多插件重复 100Hz 采样与 `[33][33]` 矩阵；提供跨特感进攻协同信号（`anne_ai_coop_signal` 默认 `1`，监听控人/胆汁/倒地事件）、经现役 Linux `server_srv.so` 实证的可选引擎原语（`CBaseAbility::StartActivationTimer`、`CCharge::EndCharge`、`CTerrorPlayer::IsInvulnerable`，缺失签名安全降级不 `SetFailState`）、完整生命周期清理与诊断命令 `sm_anne_blackboard_status`。
- 选靶单点化与配置统一：
  - `optional/AnneHappy/l4d_target_override.smx`（3.2）、`optional/AnneHappy/SI_Target_limit.smx`（2.1）与 `data/l4d_target_override.cfg`：Pre 阶段直接放行 Tank 交由 `ai_tank3` 结算；6 种常规特感在 PVS 外直接于 Pre 阶段按规则与 `SI_Target_limit` 上限确定性结算并在 Post 统一回填账本，账本升级为 O(1) 分职业计数并补齐 `OnMapEnd`/`round_start` 清理；6 种常规特感开启短粘滞 `wait`（Hunter/Jockey/Charger `0.25s`，Smoker/Boomer/Spitter `0.35s`，目标死亡/倒地/被控/安全屋/失效时立即绕过 `wait` 重选），Spitter `pinned` 改为 `0` 消除与 `ai_spitter_3` 4 控优先冲突；`SI_Target_limit` 新增单次可选原生 `IsTargetCapBlocked`（供 `SITL_TargetCapBlocks` 快路径调用）并补齐回合/换图/断连清理。
  - `cfg/cfgogl/{annehappy,annehappy_hardcore,annehappy_shotgun,alone,hunters}/shared_cvars.cfg`（`allcharger`/`witchparty` 复用 `annehappy/shared_cvars.cfg`）：统一配置 `boomer_exposed_time_tolerance 10000.0` 与 `boomer_vomit_delay 0.0`。
  - `addons/sourcemod/configs/AnneHappy/dynamic_ai_difficulty.cfg` 与 `cfg/cfgogl/{annehappy,annehappy_hardcore,annehappy_shotgun,alone,hunters,witchparty}/shared_settings.cfg`：全 6 档 `ai_ChargerTarget` 统一改为 `1`（走 `l4d_target_override` + `SI_Target_limit`），完整保留 `level6` 的 `ai_ChargerAimOffset "180"`，并显式补齐 `ai_hunter_aim_offset "75.0"`（防止热更新或从归档 AI 版本切回时引擎残留旧值 `360.0`）。
- 7 职业 AI 与辅助插件接入共享黑板（全部 optional 降级无强依赖）与轻量战术补强：
  - `optional/AnneHappy/ai_hunter_2.smx` + `gamedata/anne_ai_hunter_align.txt`：`ai_hunter_aim_offset` 默认值由 `360.0` 改为 `75.0` 并接入黑板防抖视线；修复中高台（50~399u）下扑俯角被双重截断到 `-7°` 致越顶空扑的缺陷（放开向下俯角至 `-45°`）；新增低顶/门框起扑弧线防撞顶校验；接入黑板平滑速度/预测与跨特感协同信号；内置经现役 Linux `server_srv.so` 实证且带 `verify` 字节的 AI Hunter 扑中对齐修复（`ai_hunter_pounce_align "1"`，仅在 `lunge_pounce`~`pounce_end` 动态挂卸 `SDKHook_PostThink` 同步位置/速度，不闪烁轮廓，缺失扩展/验签失败安全停用）。
  - `optional/AnneHappy/ai_boomer_3.smx`：移除对 `boomer_exposed_time_tolerance`/`boomer_vomit_delay` 的硬编码覆写，严格保持触发距离 `0.8 * z_vomit_range`（`240u`）；修复 `L4D2_OnChooseVictim` 按槽位序覆盖最近目标的缺陷；扫喷队列改为显式浮点排序、结合黑板协同信号优先集火目标，并在喷吐期间按 `0.12s` 节流动态补扫新进入射程/视野的生还者。
  - `optional/AnneHappy/ai_jockey_2.smx`：修复骗推惩罚扑/后跳/高跳及连跳速度过慢与 Z 轴覆写问题（2D 水平归一化、速度保底 `>= 275`、保留原 Z 速），接入黑板提前量、防抖视线、协同信号与连跳平滑空中修正。
  - `optional/AnneHappy/ai_charger3.smx`：`getChargeUnavoidableTarget` 及各状态切换 `m_iBetterTarget` 全路径接入 `SITL_TargetCapBlocks` + `SITL_CommitVictim` 防止绕过目标上限；起冲前对预测瞄点 `aimPos` 增加 `Charger::IsChargeBlocked` 防撞柱检测（受阻逐级回退半提前量/原位/放弃起冲）；优先接入黑板平滑速度、防抖视线、`StartAbilityTimer`、`IsInvulnerable` 避无敌帧与协同信号，并在空冲越过生还者或贴角失速（严格排除携人/砸地/排队砸地/硬直与起冲初期）时安全调用 `EndCharge` 提前收冲接平拳；修正 `L4D2_IsVisibleToPlayer` 修饰位参数为 `0`。
  - `optional/AnneHappy/ai_tank3.smx` 与 `optional/smart_ai_rock.smx`：投石与直追接入黑板平滑速度提前量；`ai_tank3` 新增投石抛物线防撞顶/门框 Hull 检测（`Combat_IsRockArcClear`）与低弧钻门框回退，`smart_ai_rock` 在低顶走廊净空不足时禁止强改高抛 sequence 49/51（保留低抛 50 防砸顶自毁）；同步扩展 `scripts/check_tank_throw.py` 与 `scripts/check_tank_turning.py` 回归用例。
  - `optional/AnneHappy/ai_smoker3.smx` 与 `optional/AnneHappy/ai_spitter_3.smx`：完整保留 Smoker 1.0.1.6 与 Spitter 落地补痰契约，接入黑板平滑速度/预测、防抖视线、协同信号与无敌帧避让（Smoker 暴露威胁优先与避无敌帧暂缓吐舌；Spitter `spitIsSafe` 识别逼近/架枪、队友落控即时放行补痰及安全态短时避让无敌帧）。
  - `optional/AnneHappy/si_push_when_spawn.smx`：可选接入 `AnneTarget_GetVictimOrDefault`（离线回退最近生还者），改为 2D 水平归一化防高落差压扁水平推力，新增前向 Hull + 下探地面 + `trigger_hurt` 防坠落虚空/深渊安全检查并补齐全生命周期清理。

### 2026年12月7日 Phase 5 刷特卡位零 Kick 原地实体复用与 5 项 Fix 0-CPU 补丁/稀疏 Detour 收编

- 刷特卡位零 Kick 原地实体复用与高台推力联动：
  - `optional/AnneHappy/infected_control.smx` 与 `scripts/check_infected_wave_timing.py`：新增 `inf_teleport_reuse_entity`（默认 `1`，范围 `0..1`，热切 `0` 时立即将待复用队列回退至原 `KickClient("Teleport SI")` 路径）；新增 `CanReuseEntityForTeleport` 严格执行 6 项准入（存活/Team 3/非 Ghost/非 Tank/未控人/非梯子/未硬直/当前不可见；满血且未着火；`m_customAbility` 有效、类名匹配且 `m_timestamp`/`m_nextActivationTimer` 冷却就绪覆盖全部 6 职业；Smoker/Boomer/Hunter/Spitter/Jockey/Charger 职业活跃态校验；`IsFakeClient` 排除真人内鬼；非踢出队列）。
  - 独立 `TeleportReuseQueue` 在 `OnGameFrame` 的 `totalSI >= iSiLimit` 闸门前执行（满场仍可零 Kick 复用且不改变 `gST.totalSI`/`gST.siAlive[]`），设 `6.0s` 等待超时双侧兜底回退 Kick 防止永驻卡死；找到安全点当帧执行二次复检，通过后零速 `TeleportEntity` + `MOVETYPE_WALK`、清理旧预留与旧账本目标（`AnneTarget_SetVictim(client, 0)`）并建立新 `SpawnTarget` 预留防止 `SI_Target_limit` 计数漂移、触发可选 `AnneNextBot_InvalidatePath`（含路径快照回调延迟一次性兜底）与 `L4D2_StartAssault()`、重置卡位计时并联动 `SIPush_ApplyOnTeleport`；若等待期间已进视野/交战则取消复用不白杀。
  - `optional/AnneHappy/si_push_when_spawn.smx`：保留 `player_spawn` 逻辑不变，导出可选库 `si_push_when_spawn` 与原生 `SIPush_ApplyOnTeleport`，供 `infected_control` 原地传送后执行同等高台安全推力。
- Fix P1 — 5 项经现役 Linux `server_srv.so` 字节实证的 0-CPU `SourceScramble` 补丁与稀疏 Detour 收编进 `fixes/`（未验签平台均优雅回退不 `SetFailState`、`OnPluginEnd` 完整还原）：
  - `fixes/l4d2_ai_damagefix.smx`（2.0.0）+ `gamedata/l4d2_ai_damagefix.txt` 与 `optional/AnneHappy/l4d2_hunter_patch.smx` 去重：收编 AI Hunter 空中打断（`CTerrorPlayer::OnTakeDamageInternal` `+0x782`）与 AI Charger 冲锋 0.333f 减伤跳过（仅作用于 AI `_ZTV7Charger` 的 `Charger::OnTakeDamage` `+0xB6`，不影响真人 Charger 与非冲锋伤害）双 0-CPU MemoryPatch（沿用 `sm_aidmgfix_enable` 位 1/2/3，双补丁就绪时零 `SDKHook_OnTakeDamage`，不可用时回退按需钩子）；从 `l4d2_hunter_patch.{sp,smx,txt}`、`configs/AnneHappy/dynamic_ai_difficulty.cfg` 与 6 份 `cfg/cfgogl/*/shared_settings.cfg` 移除重复的 `pounce_interrupt` 与 `l4d2_hunter_patch_pounce_interrupt`，完整保留 `convert_leap`/`crouch_pounce`/`bonus_damage`、空服 `lunge_pounce` 防崩并补齐 `OnPluginEnd` 还原。
  - `fixes/annoyance_exploit_fixes.smx`（0.3.0）+ `gamedata/annoyance_exploit_fixes.txt`：收编 `CReturnToLobbyIssue::CanCallVote` 0-CPU MemoryPatch 与 `sv_vote_returnlobby_allowed`（默认 `0`，补丁不可用时回退 `Listener_CallVote` 拦截），清除 CEDAPug 死代码；从 `cfg/sharedplugins.cfg` 移除加载并删除 `l4d2_vote_returnlobby_patch.{sp,smx,txt}`。
  - `fixes/l4d2_voice_mechanics_fix.smx`（2.0）+ `gamedata/l4d2_voice_mechanics_fix.txt`：改用 1 字节 `0xC3` (`ret`) 0-CPU MemoryPatch 覆写 `CTerrorPlayer::OnVoiceTransmit`（已核验全生还/全特感 Bot vtable 无子类覆写，彻底消除全员虚表挂钩，失败优雅回退真人 DHook）。
  - `fixes/l4d2_pistol_delay.smx`（2.0）+ `gamedata/l4d2_pistol_delay.txt`：改用 `MemoryBlock(4)` + `MemoryPatch` 覆写 `CPistol::GetRateOfFire+0x46` 的双枪 `0.075f` 常量地址并随 `l4d_pistol_delay_dualies` 实时更新（`OnPluginEnd` 先还原指令再释放内存块），常态 `l4d_pistol_delay_single = 0.175` 时 0 CPU（仅自定义单枪延迟时按需启用 `DynamicDetour`，未验签平台回退实体监听虚表钩子）。
  - `fixes/l4d2_clipsize_reload_fix.smx`（2.0）+ `gamedata/l4d2_clipsize_reload_fix.txt`：废除常驻双 100Hz `OnPlayerRunCmd`/`OnPlayerRunCmdPost`，改为仅在存在改弹匣武器时启用的稀疏 `CTerrorGun::Reload` 与 `CBaseShotgun::Reload` Post Detour（已核验全部 19 把跟踪武器 vtable slot 282 全覆盖）+ 命中满弹误预测边界时动态挂卸单玩家 `SDKHook_PreThink`，完整保留 MP5/AWP/单发霰弹/双枪/连狙与推击边界行为。

### 2026年12月7日 Phase 6 全职业 `actions.ext` 原生反射/微战术子状态机、AI Tank 主动打铁与 Spitter 严格单发抛物线优化

- AI Tank 原生 `Actions` 事件反射、躲火/躲集火撤掩体投石、受压取消扔石与主动打铁 `AnneTankHitProp`：
  - `optional/AnneHappy/ai_tank3.smx`（2.4.0）+ `gamedata/anne_ai_tank_actions.txt`（全项可选降级且带独立开关，默认 `1`）：
    - 在 `TankAttack` 挂接零轮询原生 `OnIgnite`/`OnInjured`/`OnStuck`/`OnMoveToFailure` 事件反射并维护活体 `inferno` 紧凑 `EntRef` 缓存；新增 `AnneTankEvade` 子状态机（`ai_tank3_evade_fire`、`ai_tank3_evade_focus`），着火/踩火自动绕避火区，1.5s 内承受高集火且距人较远时撤向无视线 Nav 掩体并于到点后优先触发掩体投石；新增两层受压取消扔石（`ai_tank3_cancel_rock_pressure`：`L4D_OnCThrowActivate` 前置门控 + 经现役 Linux `server_srv.so` 实证的 `CThrow::OnStunned(0.0)` 举石前摇中止立即转平拳反打）。
    - 新增 AI Tank 主动打铁状态机 `AnneTankHitProp`（`ai_tank3_hit_prop`，100% 走原生 `ILocomotion::Approach` + `IN_ATTACK` 原生物理绝不作弊）：零 100Hz 全图扫描（开图/回合一次性建表 + `OnEntityCreated`/`OnEntityDestroyed` `EntRef` 缓存），严格匹配 `m_hasTankGlow==1`/`prop_car_alarm` 且符合高价值 100 血铁器白名单或 `L4D_GetMass>=500`（显式排除 8 血 `handtruck` 及低伤碎片）；`0.30s` 节流评估静止铁器，结合共享黑板 `AnneAI_PredictTargetPos`（optional 降级）、无墙射线、`TR_ClipCurrentRayToEntity` 背面退 `44u`（避开 `l4d_prop_touching_rules` 挤飞）+ Tank Hull 检测及 `anne_spawn_accel` Nav 顺路校验；采用带轻量 Tank Hull 绕车侧翼与 `L4D_NavArea_GetAdjacentAreas`（可选保护）绕障路点的两阶段原生子状态机（`<100u` 收速、低矮铁器与 `tank_swing_range=56/75` 兼容到位判定、让权跳过 `Combat_PunchLockVision`/通背拳并剥离 `IN_ATTACK2` 兼容 `l4d2_block_punch_rock 1`、`L4D_TankClaw_DoSwing_Post` 毫秒标 `3.5s` 冷却/同步 `nextAttackTime` 防退态抢视角并 `Done()` 秒回 `TankAttack`），完整落实 5 条硬性防送血/防卡死中断（`2.8s` 超时、`0.5s/<20u` 或 `OnStuck` 拉黑 `8s`、`>=600 HP` 或 `OnIgnite` 止损、贴脸 `<=130u` 反打、铁器/目标失效）与全生命周期清理。
- 6 常规特感原生 `Actions` 事件反射与微战术子状态机（全项 `actions.ext` 可选降级，新增 ConVar 均默认 `1` 且支持热切秒回退）：
  - `optional/AnneHappy/ai_jockey_2.smx`（`ai_jockey_action_reflex`、`ai_jockey_action_bait`）、`optional/AnneHappy/ai_boomer_3.smx`（`ai_boomer3_action_reflex`）、`optional/AnneHappy/ai_hunter_2.smx`（`ai_hunter_action_reflex`）：接入原生 `OnShoved`/`OnStuck` 零轮询反射（按 tick 去重），硬直结束瞬间触发拉距/横向变向反制与受卡短时绕障脱困（严格保留 Jockey `ai_JockeyShovedCooldown` 与 Boomer 被推中止扫喷）；Jockey 新增 `AnneJockeyBait` 子状态机替代原 `MOVETYPE_NONE` 骗推冻结，使用 `ILocomotion::Approach`/`FaceTowards` 做平滑急停/退步/侧步诱推，诱骗结束/被推/受击/贴脸/目标失焦/骗出空推即 `Done()` 秒回扑击（`0` 或无扩展回退原 `MOVETYPE_WALK` 路径）。
  - `optional/AnneHappy/ai_charger3.smx`（`ai_charger3_action_bait`）：在 `ChargerAttack` 与 `ChargerEvade` 上新增 `AnneChargerBait` 原生子状态机，通过 `ILocomotion::Approach`/`FaceTowards` 与相邻 NavArea 绕角（可选原生保护）取代 `state_bait.inc` 100Hz 地面 `TeleportEntity`（保持上 18u 矮台阶能力）及 `ChargerEvade` `BOT_CMD_MOVE` 与看门狗，并补齐 `player_death`/`player_spawn` 跨生命周期状态清理。
  - `optional/AnneHappy/ai_smoker3.smx`（完整保留 1.0.1.6 及 Phase 1/3/4 既有改动，`ai_smoker3_action_cover`）：在 `SmokerRetreatToCover`/`SmokerAttack` 上新增 `AnneSmokerCover` 原生子状态机，当跨帧掩体搜索选中目标点时使用 `ILocomotion::Approach`/`FaceTowards` + 相邻 NavArea 绕角（可选原生保护）替代掩体撤离 `BOT_CMD_MOVE`，彻底消除与原生 `SmokerRetreatToCover` 的互斥发呆，到点/绝佳拉舌窗口/被推/受击/受卡/超时即时 `Done()` 切回。
- AI Spitter 严格单发正常冷却抛物线越障/补控优化：
  - `optional/AnneHappy/ai_spitter_3.smx`（3.0.12）+ `gamedata/anne_ai_spitter_arc.txt`（`ai_spitter3_ballistic_arc "1"`）：基于现役 Linux `server_srv.so` 反汇编实证的 `CSpitterProjectile::Create` `cdecl` 5 参 ABI（`m_flGravity=0.75f`、`1.5s` 引信）挂接可选 DHooks Pre Detour；严守绝不多吐、绝不改冷却、绝不超速红线（硬拦截 `origSpeed < 200` 低速掉酸，严格钳制 `|v| <= min(z_spit_velocity, |origVel|)`），仅针对存活 AI Spitter 正常吐出的唯一一发投射物在 `120~950u` 射程内按被控优先→主目标结合共享黑板 `AnneAI_PredictTargetPosSafe` 解算低弧及 3 档中弧越障弹道（飞行 `<= 1.32s`、4 段 Hull 射线忽略 `infected`/`witch` 防撞顶与近墙），仅改写 `vecVelocity` 返回 `MRES_ChangedHandled`，无合法解 `MRES_Ignored` 100% 保持引擎原版弹道。

### 2026年12月7日 Phase 7 C++ 原生三扩展体系（`anne_fixes` 新建 + `anne_nextbot` / `anne_spawn_accel` 升级）与 `left4dhooks` 断连优化

- 新建独立 C++ 聚合修复扩展 `anne_fixes.ext`（1.0.0）并完成 10 个 Fix SP 插件无缝让权与 CI 接线：
  - 新增 `extensions/anne_fixes/`、`addons/sourcemod/extensions/anne_fixes.{autoload,ext.2.l4d2.so}`、`gamedata/anne_fixes.games.txt`、`scripting/include/anne_fixes.inc`，并将 `anne_fixes` 纳入 `.github/workflows/build-anne-nextbot-extension.yml` Linux + Windows 构建矩阵；提供 5 个独立 ConVar（默认 `1`，支持 `1→0→1` 动态热切秒回退 SP）与诊断命令 `sm_anne_fixes_status`（输出实体 Tag 缓存与 M1/M2/M3 全部命中计数）：
    - **M1 碰撞与过滤聚合（`anne_fixes_passfilter`）**：基于现役 Linux `server_srv.so` 实证的 `PassServerEntityFilter` + `CTongue::UpdateTongueTarget` 单点 C++ Detour 与 `g_EntTag[2049]` 位图缓存，完整等价收编 `l4d2_fix_ladder_collision`、`optional/l4d2_collision_adjustments`、`fixes/l4d2_jockeyed_ladder_fix`、`fixes/l4d_fix_punch_block`、`fixes/l4d_tongue_block_fix`、`fixes/l4d2_spit_spread_patch`（含 `worldspawn` 保护）共 6 个 `CH_PassFilter` 插件；外层 SafetyHook 滞后挂接于 `collisionhook` 之上并在 M1 插件全部卸载/暂停时立即拆除保证严格 LIFO 卸载安全，无第三方 `CH_PassFilter` 监听器时直接执行等价原函数跳过 `collisionhook` C++→SP 跨界。
    - **M2 移动与射击模块（`anne_fixes_rocketjump` / `anne_fixes_firebullets` / `anne_fixes_ladderblock`）**：C++ Detour `CGameMovement::SetGroundEntity` 替代 `fixes/l4d_fix_rocket_jump.smx`、`CTerrorPlayer::PlayerRunCommand` + `CTerrorPlayer::Weapon_ShootPosition`（直接调原函数指针零自重入）替代 `fixes/firebulletsfix.smx`、`CTerrorPlayer::Touch`（`MOVETYPE_LADDER` 2 指令快路径）替代 `fixes/l4d2_ladderblock.smx`。
    - **M3 命中盒过滤模块（`anne_fixes_vomit_hitboxes`）**：C++ Detour `CVomit`/`CVomitParticle::PhysicsSolidMaskForEntity` 与 `CTerrorPlayer::TestHitboxes`（非呕吐掩码首行短路），替代 `fixes/l4d2_vomit_collision_fix.smx` 在倒地被吐期间对全子弹/散弹的 SP 尖刺。
    - 上述全部 10 个 SP 插件已接入 `anne_fixes` 检测让权并重编 `.smx`（扩展启用时不挂重型 DHook/SDKHook/RunCmd，热切 `0` 或无扩展时无缝切回原 SP 兜底）。
- 升级 `anne_nextbot.ext`（1.4.0）并优化 `left4dhooks.smx` 断连清理：
  - 新增现役 Linux `server_srv.so`/`engine_srv.so` 实证的 3 项引擎层守护与节流（全部独立 ConVar 默认 `1` 且输出至 `sm_anne_nextbot_status`）：① `SurvivorBot::IsReachable` 空指针 C++ 守护（`anne_nextbot_isreachable_fix`，`duoren/IsReachable_Detour.smx` 自动让权并支持错峰热切回退）；② `CSteam3Server::SendUpdatedServerDetails` 1.5s dirty-flag 合并节流（`anne_nextbot_throttle_server_details`，真人进出与换图 0 延迟立即放行保证 A2S_INFO 准确）；③ `CServerGameClients::ClientActive` + `EndRestoreEntities` 双 Detour 窗口跳过开图预热后已双确认 FakeClient 的冗余全实体 `PostClientActive` 遍历（`anne_nextbot_skip_bot_postclientactive`）。
  - 扩展 PathBroker 消费者覆盖全 7 职业（保留 Tank/Charger/Boomer/Spitter 原位值，新增 Smoker/Hunter/Jockey 枚举与 3 个 Forward）；将 `AnneNextBot_GetLookAheadGoal` 与 `AnneNextBot_IsJumpRouteSafe` 下沉至 C++ 原生 `IEngineTrace::TraceRay` 消除 SP 逐实体回调，`ai_path_snapshot.inc`/`ai_path_movement.inc` 优先调用 C++ 并自动回退原 SP，重编 `ai_boomer_3.smx`、`ai_spitter_3.smx`、`ai_charger3.smx`、`ai_tank3.smx`。
  - `left4dhooks.smx`：`OnClientDisconnect` 移除 `GetPluginIterator()` 全服插件遍历，改为按 `client` O(1) 重置专属 `PrivateForward` 并同步在 `OnNotifyPluginUnloaded` 清理 `g_iAnimationHookedPlugins`，杜绝插件热重载后断连触发失效句柄错误。
- 升级 `anne_spawn_accel.ext`（1.7.0）并接入 `l4d_target_override.smx`（3.3）路网距离场选敌：
  - 在既有后台 `WorkerPool` + `NavGraph` 上新增每 0.2s 刷新的生还者反向 Dijkstra 真实路网距离场（同区去重、双缓冲无锁原子切换，`SDK_OnUnload` 先撤 FrameHook 并 join 工作线程），保持原 33 个 `AnneSpawn_*` 原生 100% 向后兼容；新增 `AnneSpawn_GetNavDistToSurvivor` 与 `AnneSpawn_PickNearestSurvivorByNav`，并在 `optional/AnneHappy/l4d_target_override.smx` 中以 `l4d_target_override_nav_field "1"` 可选接入（扩展未就绪或关闭时无缝回退欧氏距离，`sm_to_status` 输出命中/回退计数）。
  - 实证解析 `.nav` `CNavArea::m_hidingSpots`（Linux `+0xCC`，`HidingSpot::Pos +0x04`/`Flags +0x1C`）与 `CTerrorPlayer::GetLastKnownArea`（vtable 331/330，缺失时安全降级），新增零射线伏击选点 `AnneSpawn_FindTacticalAmbushSpot` 与动态战术代价 A* 路点 `AnneSpawn_ComputeTacticalWaypoint`（活体火区 `+5000`、生还可见+35° 准星锥 `×2.5~4.0`、高台跌落 `×0.65`），并扩展 `extensions/anne_spawn_accel/tests/nav_graph_test.cpp` 单元测试全绿覆盖。

### 2026年12月7日 高级人机计分、特感传送与插件兼容修复

- 卸载高级人机插件时将 `sb_fix_enabled` 置零，避免后续战役积分仍被减半。RPG 会在按需加载插件时监测开关，按回合内的实际使用情况判定无购物奖励。
- 关闭 `inf_TeleportSi` 时取消尚未执行的实体复用传送并清零隐身计时。已经踢出的特感继续走补刷队列。
- 卸载 `anne_fixes` 前先摘除火箭跳和舌头修复的 SourcePawn 回退 Detour，再拆原生 Detour。扩展移除后重新安装回退，避免残留无效跳转。
- SourceScramble 不可用或缺少当前平台签名时，手枪射速、语音、AI 伤害和投票修复使用回退。Hunter 扑中对齐补丁只在签名可用时启用。改弹匣的换弹预测修复在 Detour 不可用时使用原有的按键判断，覆盖 Windows。

### 2026年12月8日 击中反馈音效漏播与可靠发送修复

- `cfg/server.cfg`：新增 `sm_cvar sv_multiplayer_sounds 128`，提高服务端单快照不可靠音效上限（默认 `20`），避免尸潮受击与枪声叠加触发 `sv_sound_discardextraunreliable` 批量丢弃。
- `anne_fixes.ext`（1.1.0）+ `scripting/include/anne_fixes.inc`：新增经 `SH_CALL` 直调引擎 `IEngineSound` 并做实时 `soundprecache` 与协议标志位严格校验的可靠单播原生 `AnneFixes_EmitSoundToClientReliable` 与单播停止原生 `AnneFixes_StopSoundToClient`（绕过 `AddNormalSoundHook` 防止 `Plugin_Changed` 将可靠过滤器降级为不可靠，独立 ConVar `anne_fixes_reliable_sound` 默认 `1` 支持热切回退，统计输出至 `sm_anne_fixes_status`），通过可靠 `SVC_Sounds` 通道彻底绕过不可靠队列截断与公网 UDP 丢包。
- `extend/l4d2_hitsound.smx`（2.10.0）与回归测试 `scripts/test_hitsound_dispatch.py`：
  - 将击中/击杀/爆头及试听音效由 `SNDCHAN_AUTO` 切换为 `SNDCHAN_STATIC`（保持 `SNDLEVEL_NORMAL`），切入客户端独立静态声道池以绕过动态池首帧低音量抢杀、`snd_max_same_sounds` 限制与 MP3 剩余采样错算抢占；优先走 `anne_fixes` 可靠单播（`sm_hitsound_reliable "1"`，扩展不可用或关闭时无缝回退 `EmitSoundToClient`）。
  - 新增同帧聚合与短窗口防抖限流（`sm_hitsound_throttle_window "0.025"`）：同帧/窗口内去重相同样本并按爆头击杀 > 击杀 > 爆头 > 命中保序；合并模式每窗口最多 1 条（允许 1 次更高优先级升级），叠加模式最多 2 条不同样本（完整保留 9 号「原叮」套装「叮+钟」组合，同时防止霰弹多弹丸或近战横扫刷爆 64 槽静态声道池）。
  - 修复 `Event_InfectedDeath` 无条件过滤 `weapon_id == 0` 导致的固定机枪（`prop_minigun*`）致死两头无声及 `sm_blast_damage_enable 1` 下爆炸击杀小僵尸无声问题，同时继续过滤无武器火焰持续烧死。

### 2026年12月8日 审核修复：刷特复用饿死、高级人机计分与插件兼容

- `optional/AnneHappy/infected_control.smx`：原地复用找点未完成时计为推迟，复用最多占用每帧一半找位切片与时间预算，仅在用满单帧实体变更上限或整帧预算时才独占本帧，修复卡位特感排队期间本波后续特感最长 6s 不刷的问题；复用队列与 Kick 重刷队列在另一侧有同职业条目时不再互相清零找点进度；仅因掉血、着火或冷却失去复用资格时保留累计隐身时间；全员被控或倒地时暂停复用；复用不再计入波次报告刷出数，也不再触发 `InfectedControl_OnSpawnCommitted`；补挂 Smoker/Hunter/Jockey 路径快照回调以清理复用后的旧路径；`player_spawn` 盖章时同步移除复用队列条目。`scripts/check_infected_wave_timing.py` 增加对应静态契约。
- `extend/l4d2_sb_fix.smx`：`sb_fix_enabled` 源码默认值改回 `0`，避免投票关闭后 `!rmatch` 将其重置为 `1` 导致 RPG 之后每局都判为无额外积分；`cfg/sourcemod/l4d2_sb_fix.cfg` 仍为 `1`（仅投票加载时执行）；开关由 `0` 变 `1` 时立即补选改进目标。
- `duoren/Witch_Double_Startle_Fix.smx`（1.2）：恢复从 Witch 生成起常驻 Think 钩子直至死亡或销毁，修复二次惊扰动画未被截断的问题。
- `duoren/IsReachable_Detour.smx`：开启 `anne_nextbot_isreachable_fix` 后下一帧复核原生修复是否生效，未生效时恢复 DHooks 兜底。
- `duoren/Defib_Fix.smx`：电击器动作 Post 回调缺失时下一帧复位计数并关闭临时 Detour。
- `fixes/l4d2_lagcomp_manager.smx`：每秒同步一次订阅者数量，未注册库的订阅插件中途加载也能立即启用 Detour。
- `l4d2_clipsize_reload_fix.smx`：换弹误判检测改为实时读取弹匣容量，并每 5s 刷新改弹匣缓存，避免其他插件绕过 `sm_weapon` 修改后缓存过期。
- `left4dhooks.smx`：插件卸载时同步清理 AnimHook 客户端列表，无插件使用时关闭全局 `SelectWeightedSequence` Detour。
- `optional/l4d2_tank_props_glow.smx`：假人过滤放行 SourceTV，恢复录像中的 Tank 道具轮廓。
- `optional/AnneHappy/l4d_target_override.smx` 与 `SI_Target_limit.smx`：Bot 与玩家互相接替时清理账本，避免目标计数漂移；换图时刷新目标上限。
- `optional/AnneHappy/ai_charger3.smx`：前方锥内任意距离仍有生还者时不再提前收冲；诱骗子 Action 启动失败时复位模式；被推结束追击后退避 1s；黑板缺少速度接口时恢复本地速度采样（`ai_hunter_2.smx` 同步）。
- `optional/AnneHappy/anne_ai_blackboard.smx`：`AnneAI_StartAbilityTimer` 的 `timestamp` 为 `0` 时统一按 `duration` 传入引擎，与回退路径一致。
- `anne_fixes.ext`：不再缓存 collisionhook 的 `CH_PassFilter` forward 裸指针，并声明可选依赖保证卸载顺序；`PassServerEntityFilter` 始终调用原函数链，不再跳过引擎判断；Windows 虚函数 Detour 仅取真人玩家 vtable；射击位置模块失活时清空缓存。（需 CI 重新构建二进制）
- `anne_nextbot.ext`：`AnneNextBot_IsJumpRouteSafe` 拒绝非有限值参数，限制速度与滞空时间并将地面采样上限设为 64 次。（需 CI 重新构建二进制）

### 2026年12月9日 对照 2.2.4.3 正式版引擎审计修复

- `optional/AnneHappy/l4d_infected_movement.smx`：仅为激活技能的真人特感按需挂载 `SDKHook_PostThinkPost`（AI Bot 保持 0 Think 钩子），在引擎 `PostThink -> UpdateAbility()` 回写 `m_flStamina = 3000.0` 之后、快照发送之前清零，消除真人 Spitter/Tank 的客户端预测回拉；补充 `bot_player_replace` / `player_bot_replace` 接管状态与钩子清理。
- `optional/AnneHappy/ai_tank3.smx`：根据 2.2.4.3 正式版 `DT_Inferno`（仅暴露 `m_fireCount` 与 `m_fireX/Y/ZDelta`），移除 `Inferno_FindNearestDanger` 中不存在的 CS:GO `m_bFireIsBurning` 死检查。
- `gamedata`（`anne_ai_blackboard.txt`、`anne_ai_hunter_align.txt`、`anne_ai_spitter_arc.txt`、`annoyance_exploit_fixes.txt`、`l4d2_ai_damagefix.txt`、`l4d2_pistol_delay.txt`、`l4d2_voice_mechanics_fix.txt`）：修正 `CBaseAbility::StartActivationTimer(float delay, float duration)` 参数文档注释，并将参考函数地址注释更新至 L4D2 2.2.4.3 `server_srv.so`（不涉及签名与补丁字节变更）。

### 2026年12月9日 改克防双克与冷却限制

- `optional/witch_and_tankifier.smx`：新增本回合 Tank 触发/生成/死亡状态追踪（结合 `L4D_OnSpawnTank_Post`、`tank_spawn`、`tank_killed`、`player_death`、存活 Tank 检测及引擎 `m_bTankThisRound` 消耗状态）与 3 秒改克防覆盖冷却，导出 `IsTankSpawnedThisRound` 与 `GetTankChangeCooldown` 接口，并在 `SetTankPercent` 入口兜底拦截，防止本回合克已触发、存活或死亡后再次将 `m_bTankThisRound` 置回 `true` 导致刷出 2 只 Tank。
- `optional/AnneHappy/l4d_boss_vote.smx` 与 `optional/l4d_boss_vote.smx`：`sm_ftank` 及 `sm_voteboss`/`sm_bossvote`（含发起投票与投票通过生效前二次校验）统一接入本回合 Tank 锁定与 3 秒禁止覆盖限制，并同步补齐 8 种语言翻译词条（`TankAlreadySpawned`、`TankChangeCooldown`）。


### 2026年12月9日 三方图终点安全门误判推倒修复

- `left4dhooks.smx`（`scripting/l4dd/l4dd_natives.sp`）：重做 `L4D_GetCheckpointFirst()`、`L4D_GetCheckpointLast()` 及 `IsPositionInSaferoom()` 的起终点判定逻辑，改为围绕门体两侧与门心采样 nav 区域并结合 `info_changelevel` / `trigger_changelevel` 触发盒、`TerrorNavMesh::GetInitialCheckpoint`（含无 Landmark 回退）与 `NAV_SPAWN_PLAYER_START` 属性判定，同时过滤无效负流距离（`-9999.0`）并按地图最大流距离中点区分前半程/后半程，修复非首关开局无安全门、流距离受阻断或短图/回路三方图（如活死人黎明 DC M3）误将终点安全门识别为起点安全门的问题（Issue #200）。
- `extend/l4d_safe_door_spam.smx`（1.21.1）、`extend/l4d2_door_lock.smx`（2.14）与 `scripting/include/anne_checkpoint_door.inc`：新增共用的起点安全门防御校验（检查 `info_changelevel` 触发盒及门周 nav `PLAYER_START`/有效前半程流距离）；`l4d_safe_door_spam` 拒绝将终点或无法确认为起点的安全门挂载“一推就倒”钩子并在确认属于换图区时转交终点防刷门逻辑，`l4d2_door_lock` 仅锁定/解锁并监听已验证的起点安全门实体引用，防止非首关误锁终点安全门触发按 E 损坏无法通关。

### 2026年12月9日 削弱 MP5：收紧中远距衰减、下调单发与打克伤害并恢复原生穿透

- 依据 NewAnneWeb `2026-12` 枪械平衡统计（12 月 3–9 日药役样本：`AnneHappy` 829.7 小时、`AnneHappyPlus` 780.5 小时）：MP5 在两套配置中持有每秒有效伤害均位居五把 T1 主武器第一（`AnneHappy` 39.0 对 Uzi 34.9 / 消音 34.6 / 铁喷 36.3 / 木喷 36.9；`AnneHappyPlus` 54.5 对 49.2 / 47.7 / 51.5 / 47.1），`AnneHappyPlus` 持有占比升至 36.3%（主力分段 37.7%，实战前 1%–5% 玩家达 63%），单人持枪打克 DPS 亦明显领跑（`AnneHappy` 74.6 对 64.5–68.3；`AnneHappyPlus` 110.4 对 90.4–107.6）；同玩家 L4 专家配对确认其相对 Uzi 存在 +3.3%–+5.1% 的真实枪械溢出（`zonemod` 表现正常，不作改动）。
- `cfg/vote/weapon/AnneHappy.cfg`：MP5（`smg_mp5`）`damage` 31 → 30，`rangemod` 0.945 → 0.93，`gainrange` 600 → 480，`range` 2200 → 2000，`tankdamagemult` 0.92 → 0.89，移除 `penlayers` / `penpower` / `charpenmaxdist` 覆写以恢复引擎原生穿透（`2 / 30 / 0`，与 Uzi、消音 SMG 一致）。
- `cfg/vote/weapon/AnneHappyPlus.cfg`：MP5（`smg_mp5`）`damage` 33 → 32，`rangemod` 0.955 → 0.935，`gainrange` 600 → 480，`range` 2200 → 2000，`tankdamagemult` 0.86 → 0.83，同步移除 `penlayers` / `penpower` / `charpenmaxdist` 覆写恢复原生穿透。
- 60 发弹匣、2.7 秒换弹、射速以及全部站/蹲/移动散布参数（`0.48 / 0.28 / 2.2 / 0.15`）保持不变，保留站定中远距卡宾手感。
- 按弹道模型与历史样本回放估算，MP5 站立主导区间从约 320–1170u 收束至约 380–910u（`AnneHappy`）/ 390–900u（`AnneHappyPlus`），将近中距（约 260–390u）归还消音 SMG、将约 860–900u 以外远距及跑打归还 Uzi；预计持有每秒有效伤害降至约 36.6（`AnneHappy`，约 -6.2%）/ 51.8（`AnneHappyPlus`，约 -5.0%），单人持枪打克伤害综合降约 8.4%（同场打克 DPS 约降至 70.6 / 102.3，对齐铁喷与消音）。以上为模型与日志回放估算，上线后需结合新实战数据复核。


### 2026年12月11日 收紧非音理档特感空中技能边界与地面出招连跳冲突

- `optional/AnneHappy/l4d_air_abilities_patch.smx`：将 Charger 空中冲锋补丁（`CCharge::ActivateAbility`）从全档常驻补丁组移入 `l4d_air_abilities_patch_neri`（默认 `0`，仅音理 `level6` 开启），并同步在插件卸载时释放 `MemoryPatch` 句柄；简单至极限档引擎层不再常驻解锁 Charger 空中冲锋。
- `optional/AnneHappy/ai_smoker3.smx`（1.0.1.7）：非音理档（`ai_smoker3_jump_pull 0`）下，离地帧兜底剥离原生 AI 的 `IN_ATTACK`；地面且技能就绪并进入吐舌射程或已按下 `IN_ATTACK` 时停止叠加插件连跳，地面已按 `IN_ATTACK` 的出舌帧同时剥离 `IN_JUMP | IN_DUCK`，修复 Smoker 边连跳边蓄力及落地带惯性滑空出舌的观感与抢帧问题；音理档（`ai_smoker3_jump_pull 1`）保持原空拉逻辑不变。
- `optional/AnneHappy/ai_boomer_3.smx`（3.0.14）：非音理档（`ai_BoomerJumpVomit 0`）下，未喷吐且离地时兜底剥离 `IN_ATTACK`；地面准备喷吐帧剥离 `IN_JUMP | IN_DUCK` 并跳过连跳分支，修复 150u–240u 区间内同帧连跳起跳把地面喷吐顶掉的问题；音理档保持原跳喷行为不变。
- `optional/AnneHappy/ai_charger3.smx`（1.0.1.22）：在 `Charging`、`Approach`、`Locked` 空中分支、爬梯帧以及 `OnPlayerRunCmd` 主入口统一兜底剥离非冲锋态的离地 `IN_ATTACK`，杜绝状态切换空窗在空中漏发冲锋。
- `addons/sourcemod/configs/AnneHappy/dynamic_ai_difficulty.cfg` 与 `addons/sourcemod/configs/confogl_untracked_cvar_resets.txt`：`level1`–`level5` 全部显式补齐 `ai_smoker3_jump_pull "0"` 与 `ai_BoomerJumpVomit "0"`，不再仅依赖运行时基线恢复；并将 `ah_ai_dynamic_fixed_level`、`l4d_air_abilities_patch_neri`、`ai_smoker3_jump_pull`、`ai_BoomerJumpVomit`、`ai_spitter3_air_spit` 加入 `confogl_untracked_cvar_resets.txt`，确保换模式或 `!rmatch` 时可靠复位。

### 2026年12月11日 纯净战役、写专、绝境新增单通模式

- 新增 `cfg/cfgogl/purecoop_solo`（纯净战役单通，`PureCoop Solo 1.0`）、`cfg/cfgogl/purerealism_solo`（纯净写专单通，`PureRealism Solo 1.0`）与 `cfg/cfgogl/puremutation4_solo`（纯净绝境单通，`PureMutation4 Solo 1.0`）：在各自原版纯净配置的基础上锁定 `survivor_limit 1`、`z_difficulty "Impossible"` 与 `l4d_multislots_survivors_manager_enable 0`，不限制 `sv_maxplayers`（允许他人进服旁观），其余规则与插件栈与纯净模式保持一致。
- 同步在 `addons/sourcemod/configs/matchmodes.txt`、`addons/sourcemod/configs/cfgs.txt` 以及 `extend/new_player_guide.smx`（含全 6 语言 `new_player_guide.phrases.txt` 翻译）中补齐上述三个单通模式入口。

### 2026年12月11日 修复 sm_team_preset 管理员权限校验失效

- `extend/anne_team_preset.smx`：`sm_team_preset` 由 `RegConsoleCmd` 注册（命令本身无管理员标志），原先 `CheckCommandAccess(client, "sm_team_preset", ...)` 会命中该命令并按其 0 标志判定，导致任何玩家都能在控制台执行此命令切换模式、特感数、AI 难度与地图。现改为 `override_only` 方式校验，仅按 `admin_overrides` 或默认的 `ADMFLAG_GENERIC` / `ADMFLAG_CHANGEMAP` 放行，与 `docs/plugin_commands.md` 中的管理员限定一致。

### 2026年12月11日 恢复 Boomer 被推后的喷吐延迟

- `optional/l4d2_m2_control_eq.smx`：12 月 8 日去重时删除的 Boomer 分支与 `l4d2_m2_boomer_block_vomit_delay`（默认 `1.0`）恢复。`fixes/l4d2_boomer_shenanigans.smx` 只把喷吐冷却推到推击后约 1.0 秒，大致就是硬直结束的时间，两者并不重复；删除后 Boomer 被推、硬直一结束就能立刻喷吐。恢复后在硬直结束时再补 1.0 秒延迟，与上游 ZoneMod 行为一致，影响 zonemod、eq、pmelite、zoneretro、apex、acemodrv、neomod、zonehunters、nextmod、deadman 等加载该插件的配置。

### 2026年12月11日 修复 Smoker 侧向连跳加速方向错误

- `optional/AnneHappy/ai_smoker3.smx`（1.0.1.8）：修复 `checkeEnableBhop` 纯侧移连跳加速方向错误。原先在未朝目标移动（不可见、远离或撤退）分支中 `vDir` 残留 `GetVectorAngles` 角度导致叉积总推向世界 X 轴，且叉积 `{0,0,1} × baseFwd` 手性相反导致左右平移加速互反。现未朝目标移动分支直接沿已通过 `nextTickPosCheck` 校验的当前水平速度方向叠加加速，朝向目标且纯侧移时修正为 `baseFwd × {0,0,1}`（右移向右推、左移向左推）。

### 2026年12月12日 音理档 Charger 主动空中冲锋与移除提前终止冲锋

- `optional/AnneHappy/ai_charger3.smx`（1.0.1.23）：
  - 新增 `ai_charger3_air_charge`（默认 `0`）。此前收紧空中技能时在所有档位剥离离地 `IN_ATTACK`，且 `Charging` 空中分支既未解除 `Approach`/`Bait` 写入的人为冷却延迟也未主动发起冲锋，导致开启 `l4d_air_abilities_patch_neri` 的音理 `level6` 无法空中冲锋。现非音理档（`0`）保持离地禁止冲锋；音理档（`1`）在 `CH_STATE_CHARGING` 离地且非爬梯帧，满足视野、高度可达、目标非无敌帧、进入 `commitDist` 且预测瞄点未被阻挡时，直接解除人为冷却延迟、预测瞄准并主动按 `IN_ATTACK` 发起空中冲锋；其余非起冲帧、高度不可达与爬梯帧继续剥离离地 `IN_ATTACK`。
  - 移除 `tryAbortWhiffedCharge`（不再在空冲越过生还者或贴角失速时调用 `AnneAI_EndCharge` 提前收冲），让 AI Charger 完整执行冲锋流程而不再自行提前终止冲锋。
- `addons/sourcemod/configs/AnneHappy/dynamic_ai_difficulty.cfg` 与 `addons/sourcemod/configs/confogl_untracked_cvar_resets.txt`：`level1`–`level5` 显式设置 `ai_charger3_air_charge "0"`，`level6` 设置 `"1"`，并加入换模式 / `!rmatch` 复位列表。

### 2026年12月12日 消音 SMG 远距伤害与 Anne+ 木喷装填调整

- NewAnneWeb 12 月 3–12 日药役统计显示，消音 SMG 在 1200u 以外命中特感时，Anne 和 Anne+ 平均每次仅造成 1.14 和 1.18 点有效伤害。
- 两套配置将消音 SMG 的 `range` 从 1400 调至 1800，`gainrange` 从 450 调至 400。按弹道模型估算，1200u 处单发伤害分别从 1.4 和 1.5 提高到 7.3 和 7.9。MP5 的 `gainrange` 保持 480，Uzi 不变。
- Anne+ 木喷的 `reloaddurationmult` 从 0.77 降至 0.72，连续装填 8 发预计节省约 0.19 秒。铁喷保持 0.77。Anne 的两把喷子和所有武器的对 Tank 伤害倍率不变。

### 2026年12月12日 Charger 近战后跳改为斜向后撤步

- `optional/AnneHappy/ai_charger3.smx`（1.0.1.24）：
  - 此前面对持近战目标时，后跳严格沿「目标 → Charger」方向起跳，叠加连跳加速度，空中把朝向对齐速度方向整个转身背对玩家，落地后还能立刻再跳，观感像被弹飞。
  - 参考引擎 `CTerrorMeleeWeapon::TestMeleeSwingCollision`（挥砍是从眼睛沿挥砍弧做 `melee_range` 射线扫描），横向错开比纯后退更能离开扫描弧：后跳方向改为在正后方基础上随机侧偏 30°–50°，优先沿当前绕圈方向，落点不安全再换另一侧，最后才退回正后方；三个方向都不安全时沿用原逻辑转为冲锋。
  - 后跳水平速度固定为跑速的 70%，不叠加连跳加速度。起跳和空中都正对目标。
  - 落地帧先计时，再判断下一步行动。0.9 秒内只能在地面后撤，切换目标或退出近战博弈也不会重置后跳冷却。

### 2026年12月12日 特感选靶与出招调整

- Spitter 仅为同一目标等控，最多等 2 秒。吐痰起手时记录目标，出痰时只对原目标做越障和预判，预判最多 0.5 秒，水平修正最多 15°。目标变化或无法核实原生目标时保留原弹道。单发和冷却不变。
- Tank 仅在普通投石起手前判断贴脸和集火压力。集火伤害按 0.1 秒分段累计。取消举石途中主动转拳、受集火找掩体和掩体优先投石，保留躲地火、打铁和反卡位投石。
- Jockey 每轮贴近同一目标只抽一次骗推，中断后不会卡住下一轮。推击开始 0.2 秒后才判定空推，推中其他特感也算命中。骗推后的快速反扑要求原目标仍可见、可骑且技能就绪。
- Charger 主动换靶和起冲前都会排除已被 Smoker、Hunter、Jockey 或 Charger 控住的目标。冲出后的自然碰撞不变。
- Anne 七个模式重新加载 `l4d2_m2_control_eq` 并开启 `l4d2_m2_boomer_only`。Boomer 硬直结束后至少再等 1 秒才能喷，原有更长冷却保留。其他特感和生还者推击惩罚不变。

### 2026年12月12日 特感高台下落调整

- 普通、硬核和全喷药役关闭特感出生及卡位传送后的额外推力。刷点选择不变。
- Boomer、Charger 和 Spitter 沿导航下高台前会检查通道和落点。Spitter 优先在高处吐痰或等控。平地连跳、防坠落和 Charger 冲锋高度限制不变。

### 2026年12月13日 特感高台连跳

- Boomer、Charger 和 Spitter 接近导航标出的下落点时，按本次连跳加速、限速后的水平速度和高差预测落点。下方目标够远、跳跃路线和落点安全时继续连跳。容易跳过头或跳跃受阻时，保留惯性走下安全路线。两条路线都不安全时交给原生 AI。
- 高台续跳沿用各自的首跳和落地加速规则，不额外加速。落地后可继续连跳。

### 2026年12月13日 特感找位重试

- 传送重刷找不到位置时，下一次机会优先给普通刷特。整队都在等待时，本帧停止尝试。
- 同一职业的导航找位和导演兜底全部失败后，重试时允许有限数量的后方候选，并限制低点和后方的合计扣分。连续失败时重试间隔从默认 0.1 秒逐次翻倍，最长 1 秒。视线、距离、落地安全和路径检查保持不变。

### 2026年12月13日 模式卸载与跨模式切换参数防污染

- `plugin_manager` 1.1.0 在进入模式前记录清单内参数的值和上下限。卸载或切换模式时，等模式插件退出后再恢复。仅对清单内新出现的参数使用注册默认值。Confogl 保留快照供插件管理器热重载后取回，缺少快照或关闭自动恢复时沿用原有清单兜底。
- 动态难度、地图配置和 Tank 插件在 Confogl 重置前撤销临时改动。修复生还者和特感人数上限、刷特开关、特感数量保护及 Tank 道具淡出设置残留。竞技模式的 11 个网络参数改由 Confogl 跟踪。切换时使用旧模式的卸载配置。
- `sv_pure` 默认恢复进模式前观测到的等级，未知时跳过。退出到普通服后按需重跑 `anne_p.cfg`。新增 `pm_cvar_baseline_capture`、`pm_cvar_baseline_restore` 和 `pm_cvar_baseline_diff` 诊断命令。
- 修正 22 个 `not0721_*` 模式的参数注册顺序，消除 AI 减伤参数重复注册。仓库检查会展开模式配置，检查重复注册、失效的引用和卸载顺序。

### 2026年12月13日 Mixmap 关闭后重复关卡修复

- 修复停止或卸载 `l4d2_mixmap` 后，过关可能重回本关的问题。停止时会清除混图指定的下一关，并取消待执行的换图和自动续局。

### 2026年12月13日 合作模式真角色选择与跨代配套修复

- 合作与 PVE 模式（AnneHappy、Coop、Realism、Mutation4、PureCoop、Not0721 等）新增 `duoren/` 真角色选择三件套（`l4d2_survivor_set_manager`、`l4d2_survivor_identity_manager`、`All_round_survivor_identity_select`），统一通过 `cfg/sourcemod/pve_character_select.cfg` 加载，对抗模式保持关闭。全员可在安全区内使用 `!csm` 切换真实角色身份与语音，禁止同角色重复（已占用角色走 Bot 确认或玩家互换流程），跨代选角默认仅对管理员开放（`All_round_block_cross_generation 2`），同时在一代与二代地图均启用 8 角色池并优先保留一代图原主角。`join.smx` 在新选角插件运行时自动让出 `sm_csc` 与管理菜单入口。
- 配套接入 `l4d2_restart_equipment_manager`（仅在 Coop、Realism、Mutation4、PureCoop、Not0721 等战役类模式加载，团灭重启按 UserId 准确恢复装备与角色，不包含手动放弃存档指令，对抗与药役不加载）、`l4d2_cameo_isolation`（隔离 L4D2 客串图守卫者演出与误传送/误踢）、`l4d2_survivor_slot_mirror`（一代图角色选择器向二代角色镜像传送）、`l4d2_prevent_inputkill`（拦截 `CBaseEntity::InputKill()` 误踢真人）与 `l4d_forcefinalestart_fix`（防止 `ForceFinaleStart` 救援卡死）。
- 升级 `duoren/Charger_Collision_patch` 至基于 SourceScramble 的 v2.0.1（不再缩减 `z_charge_*_force` 撞飞力度），新增 `duoren/l4d2_witch_pursuit_manager` 替换旧版 `Witch_Target_patch` 并移除被替代的 `l4d2_character_manager`，搭配常驻的 `survivor_afk_fix`、`Defib_Fix` 与改用 `RequestFrame` 的 `l4d2_RemoveSurvivorDeathModel`，并将 `duoren_on/off/off2.cfg` 收敛为仅切换 5-8 人专用插件。
- 玩家加入时仍会自动减少角色重复。需要 `sm_setleast` 或在切换角色池时自动重排全队，可手动加载 `l4d2_survivor_identity_setleast`。客串插件默认关闭无名站位清理，手动开启后也只在非救援客串图每回合开局检查一次，保留多人救援站位。
- Charger 仅在冲锋期间监听碰撞音效。Witch 默认沿用地图的安全屋规则，开启安全屋追击时才单独挂接该判断，移除了全局脚本取值监听。尸体扫描只响应涉及生还者或其尸体的换队和断线事件。

### 2026年12月13日 管理员多优先级角色喜好与数据库持久化

- 在 `l4d2stats.RPG` 表新增 `SURVIVOR_PREF` 与 `SURVIVOR_PREF_FORCE` 字段（附带幂等迁移脚本 `database/migrations/20261213_survivor_preferences.sql` 与 `rpg.sp` 自动补列），由 `rpg.smx` 统一加载缓存并通过 `rpg.inc` 暴露 `L4D_RPG_GetSurvivorPref`、`L4D_RPG_SetSurvivorPref` 与 `L4D_RPG_OnClientDataLoaded`。
- 合作/PVE 模式（`duoren/All_round_survivor_identity_select.smx`）与对抗/通用模式（`extend/join.smx`）均接入管理员多优先级角色喜好：通过 `!cpref`、`!csm`（PVE）或 `!c`（对抗/通用）菜单可按顺位管理喜爱角色及强制顶替开关。进队或开局按免疫等级降序自动切换，非管理员与免疫等级严格更低的管理员占用时可按顺位顶替并自动顺延被顶管理员的下一顺位，同免疫等级先来先到。
- PVE 模式下离开安全区后中途加入同样支持自动切换与原地无感顶替（保留原玩家位置、血量、装备与战斗动作，不强制重装备武器打断换弹/打药/开火，并同步刷新帽子挂点与避免把非管理员换入禁用跨代角色）；对抗/通用模式限定仅在首名生还者离开起始安全区前自动生效。

### 2026年12月14日 修复生还者 Hunter 模型/轮廓残留与武器动作状态异常

- 修复轮廓与皮肤残留导致地图滞留 Hunter 轮廓的问题：`extend/rpg.smx` 修正 `player_afk` 误读 `userid` 字段（改为 `player`），在换队离开生还者（含切旁观/闲置）、死亡、断线与 `RainbowPlayer` 钩子中统一清除 `m_iGlowType`/`m_glowColorOverride`/`m_nGlowRange`/`m_nGlowRangeMin` 及皮肤渲染色，并阻止非生还者或死亡状态下通过 `!rpg` 菜单直接写入实体轮廓/皮肤（仅保存偏好待重生生效）；`extend/l4d2_item_hint.smx` 在断线、重生、换队、死亡及 Witch 击杀时同步清理高亮实体与计时器，并补充实体索引越界保护。
- 修复生还者变成 Hunter 模型及换队/重开模型污染：`duoren/l4d2_restart_equipment_manager.smx` 禁止非生还者或持有 `models/infected/` 模型的实体覆盖 `PlayerSaveData` 的 `ModelName`/`character` 或按感染者模型匹配 Bot 存档；`duoren/l4d2_survivor_identity_manager.smx` 修正 `Hook_SetCharacter_Pre` 中 `DecideNewSurvivor` 修改参数后未返回 `MRES_ChangedOverride` 的问题，清理 Linux 下的 `g_bDirectJoinPending` 残留标志，并在 `SetCharacter_Post`、`TakeOverBot_Post` 与 `Event_PlayerSpawn` 检测修复存活生还者的空模型或 `models/infected/` 模型并重置 `PlayerAnimState`；`extend/join.smx`（`join_character_select.inc`）阻止 `RestoreSurvivorSwapIdentity` 传播感染者模型并按角色组（含 L4D1 映射）兜底修复后重置 `PlayerAnimState`。
- 修复换模与强制切枪引起的姿势僵直/动作状态异常：`duoren/All_round_survivor_identity_select.smx` 在 `GetModelIndex` 与 `IsGettingUp` 中增加 `models/survivors/survivor_` 前缀与长度校验，并在换模与重装备武器后重置 `PlayerAnimState`；`extend/fornite_l4d.smx` 在结束动作时还原被修改的 `m_fEffects` 标志位，补全闲置（`player_bot_replace`）和换队（`player_team`）中断动作清理，恢复武器时优先调用引擎 `Weapon_Switch`；`optional/l4d2_melee_shenanigans.smx` 仅对存活且未倒地的生还者触发 Tank 拍飞切主武器，并改用引擎 `Weapon_Switch` 替代直接覆写 `m_hActiveWeapon` 且保留掏枪间隔。

### 2026年12月14日 暂时关闭插件自动更新

- 将全部 9 个模式配置（`annehappy`、`annehappy_hardcore`、`annehappy_shotgun`、`alone`、`allcharger`、`coop`、`hunters`、`mutation4`、`witchparty`）中的 `join_autoupdate` 暂时关闭（改为 `0`），配套服务端自动更新清单统一返回空响应，避免插件自动覆盖或回滚。

### 2026年12月14日 管理员关闭自身友伤与弹药包限额开放

- `extend/rygive.smx`（1.2.5）新增管理员关闭自身友伤功能：具备 `ADMFLAG_GENERIC` 权限的真管理员（排除仅拥有 `c` 权限的 `ServerGuest`）在 PVE/合作/Anne 模式下可通过独立命令 `!noff`（支持 `on`/`off`）或 `!rygive` → 杂项 → `自身友伤` 开关自身对队友造成的友伤。
- 开启后按需动态挂载 `SDKHook_TraceAttack` 与 `SDKHook_OnTakeDamage`（无人开启无敌或关闭友伤时不挂载），双重拦截管理员对其他生还者队友的枪械、霰弹、近战、火焰及爆炸友伤（消除受击抖屏并早于 `l4d2_godframes_control_merge` 的 T1 霰弹友伤聚合），同时保留管理员自伤与对抗/清道夫模式禁用保护。开关仅当前会话有效，切换仅私聊提示管理员本人，不影响本局积分与速通有效判定（`INDEX_VALID`）。
- 开放普通管理员（免疫等级 `<= 90`）在 `!rygive` 物品菜单中刷出燃烧弹药包与高爆弹药包（合计单回合上限 3 个，按 SteamID 跨重连计数并同步计入单回合总刷物 20 次上限，隐藏“所有”目标并做服务端拦截防绕过）；仍禁止普通管理员直接刷燃烧/高爆子弹（`incendiary_ammo` / `explosive_ammo` 仅限免疫等级 `> 90`），普通弹药（`ammo`）维持可用。

### 2026年12月14日 修复 Anne 版本切回最新版失败、模式切换看门狗重启与早期版本高特槽位受限

- 修复 Linux 端投票切回当前 Anne 版本失败：`addons/sourcemod/configs/annehappy.txt` 与 `multiplayermode.txt` 中的「26-12月测试版」命令由 `sm_fchmatch AnneHappy` 统一改为与 `cfg/cfgogl/annehappy` 目录一致的小写 `sm_fchmatch annehappy`，并在 `confoglcompmod.smx`（`includes/configs.sp`）增加 `cfg/cfgogl/` 大小写无关目录解析兜底；`scripts/check_infected_version_wiring.py` 同步加入大小写敏感校验。
- 修复 `sm_fchmatch` / `sm_fm` 单帧卸载并重载大量插件超时触发 Linux SRCDS 5 秒 `Alarm clock` 看门狗重启：`plugin_manager.smx`（1.2.0）改为通过 `RequestFrame` 按批拆帧卸载插件，并新增 `PM_ClearStagedCfgs` / `PM_QueueStagedCfg` / `PM_IsStagedExecPending` 将 `generalfixes.cfg`、`confogl_plugins.cfg`、`sharedplugins.cfg` 及其嵌套 `exec` 展开后分批跨帧执行；`confoglcompmod.smx`（`ReqMatch.sp`）在 `sm_fchmatch` 刷新后延迟一帧加载新模式，并等待分段加载全部完成后再执行 `confogl.cfg`。
- 修复从 26-12（≥6 特）直接切换至早期兼容版（`Anne7-7` / `Anne10-10` / `Anne11-28` / `Anne22-2`）时 `z_max_player_zombies` 与其上界被卸载清理还原回 4 导致高特槽位受限的问题：通过 `scripts/build_anne_ai_archive.py` 与 `scripts/anne_ai_profiles.json` 为 `optional/AnneHappy/ai_versions/compat/settings.smx` 增加 `l4d_infected_limit` 监听与 `z_max_player_zombies` 上界同步，并在卸载时恢复原值与原上界。

### 2026年12月14日 修复管理员角色喜好、互换与重开恢复

- 角色喜好统一检查 `sm_cpref` 权限。读取失败时禁止用空顺位覆盖存档，新用户按 SteamID 立即提交保存，写入失败时提示本人。开局按免疫等级排序，同级先连接者优先。通用模式下，暂离时被顶替的管理员在离开起始安全区前接管回来会重新匹配喜好。
- PVE 互换申请可分组并行，独立超时。互换时复核双方跨代权限和 Bot 归属，暂离管理员保留免疫保护。死亡角色保留占位，强制顶替找不到合规的替代角色时尝试下一顺位。
- 团灭重开时仅用有效角色编号和模型改写存档，修复异常模型后重置动画。跳舞结束只还原舞蹈改动的特效位。接管 Bot 失败时保留 Witch 原追击目标。
- 一代地图在 0.75 秒内对至少两名不同的存活生还者发出站位指令时，才触发配对镜像和全队补位。

### 2026年12月14日 `anne_fixes`（1.2.0）从引擎层根治 CFG 中文注释截断与控制台 `jockey` 空指针崩溃

- `anne_fixes.ext`（1.2.0）+ `gamedata/anne_fixes.games.txt`：新增 Linux `engine_srv.so!COM_ParseLine` 4 字节原地补丁（`anne_fixes_cfg_utf8_fix`，默认 `1`，支持热开关并在卸载时完整还原），将 4 处有符号字节加载 `movsbl`（`0F BE`）修正为无符号 `movzbl`（`0F B6`），彻底解决 `.cfg` 中的 UTF-8 中文注释被误截断并把注释后的英文词（如 `Jockey`、`kick`）当成独立命令执行的问题。
- `anne_fixes.ext`（1.2.0）：新增 `FindPickerEntityClass`、`FindPickerEntity`、`FindEntityClassForward` 空玩家指针（`pPlayer == NULL`）防护 Detour（`anne_fixes_picker_null_guard`，默认 `1`，统计输出至 `sm_anne_fixes_status`），即使在 `sv_cheats 1` 下由服务端控制台/RCON 执行 `jockey` / `jockeyme` 等调试命令也不再触发 `CBasePlayer::EyeVectors` 空指针段错误。
- 加固 `scripts/run_nav_wave_matrix.py` 与 `scripts/export_navgraph_batch.py` 退出清理逻辑：在 `changelevel` 之前优先恢复 `sv_cheats 0` / `sb_stop 0`，在 `PRODUCTION_RESTORE_CVARS` 中兜底生产安全 cvar，卸载测试插件前先执行 `sm plugins load_unlock`，并逐条隔离 `finally` 清理命令异常。
- 补充 `docs/extensions.md`、`docs/anne_fixes.md`、`docs/anne_nextbot.md`、`docs/anne_spawn_accel.md`、`extensions/{anne_fixes,anne_nextbot,anne_spawn_accel,actions}/README.md` 及 `README-AnneHappy-zh-cn.md` 原生扩展文档，完整列出全部自研/定制/第三方扩展的修复项、可替代范围、仍须保留的伴生 `.smx` 边界、ConVar 开关与诊断方式。

### 2026年12月14日 Anne 最新版特感友军硬直设置对齐药抗（ZoneMod）

- 将全部 7 个 Anne 模式（`annehappy`、`annehappy_hardcore`、`annehappy_shotgun`、`alone`、`allcharger`、`hunters`、`witchparty`）的 `shared_settings.cfg` 中 `l4d2_disable_si_friendly_staggers` 由 `7` 改为 `2`，与药抗（ZoneMod）保持一致：仅保留屏蔽 Charger 撞击（`BLOCK_CHARGER = 2`）对友军特感的硬直，移除 `BLOCK_BOOMER`（`1`）与 `BLOCK_WITCH`（`4`），在最新版（`2026-12测试版`）恢复胖子被打炸（含打断控人）及 Witch 奔跑冲撞对周围特感的原版硬直效果。
- 通过 `scripts/anne_ai_profiles.json` 与 `scripts/build_anne_ai_archive.py` 为全部 11 个历史归档预设（`compat` 与 `22-06`–`26-08`，覆盖 16 个旧版本）的 `settings.smx` 固定写入 `l4d2_disable_si_friendly_staggers "7"`（卸载时恢复原值），确保投票回退至历史版本时仍保持旧版全屏蔽（Boomer/Charger/Witch 均不硬直友军特感）的行为；同步将 `l4d2_disable_si_friendly_staggers` 加入 `addons/sourcemod/configs/confogl_untracked_cvar_resets.txt` 复位清单，并在 `scripts/check_anne_ai_archive.py` 增加对应校验。

### 2026年12月14日 普通药役武器投票与旧版 Anne+ 积分调整

- 从 2026 年 12 月测试版起，普通药役固定使用标准 Anne 武器，取消武器配置投票。旧版保留武器投票，10 特及以上可选 Anne+。其他模式不变。
- 旧版普通药役出门后只要用过 Anne+，本回合安全屋过关、最终救援和无商店额外奖励均按原分的 60% 结算，切回标准武器也一样。六种普通特感的击杀分（含爆头）仅在击杀时启用 Anne+ 才按 80% 结算。折扣在原有加成和减免后计算，向下取整。其他加分与扣分不变。

### 2026年12月14日 特感落点、空中技能和舌头遮挡

- 普通刷特、导演兜底、卡位重刷和原地传送统一使用检查通过的贴地坐标。脚下须有实体支撑、同层可走的导航区和通往生还者的路线。高于生还者眼位时，最小间距按水平距离计算。Tank 脱困传送也检查落点并清除旧速度。允许高台推力的模式会在施力前复查脚下和目标高差。
- AI 口水、胖子、牛和舌头在技能起手时复核难度与梯子状态。专家及以下禁止空中起手，5 档仅允许口水，6 档允许四种。口水地面起手后在出弹前暂停连跳，仍可落地补吐。保留合法高台下落和已发动的冲锋。
- 舌头命中和持续拉人时检查实际受害者。实体同时挡住头部和胸部时无法抓住，已经抓住的会松开。露头的低掩体不会仅因挡胸而断舌。
- 修复 AI 胖子近身时一直按住攻击却不喷的问题。目标仍可见、在近距离内且技能就绪时，若半秒仍未起喷，松开一帧再试。被推保护期、硬直和正常冷却期间不会补喷。

### 2026年12月14日 标准 Anne 武器调整

- Uzi、消音冲锋枪和 MP5 的基础伤害分别从 24、29、30 提高到 25、30、31，换弹时间分别缩短至 1.70、1.82、2.60 秒。下调三把枪对 Tank 的伤害倍率，使同距离单发伤害基本不变。
- MP5 射击间隔缩短至 0.073 秒，蹲姿最小散布降至 0.27。MP5 和消音冲锋枪的散布恢复速度分别提高至 6.0 和 5.5。
- 木喷和铁喷的装填时间倍率分别降至 0.75 和 0.84，单喷伤害不变。Anne+ 武器不变。

### 2026年12月15日 修复模式切换时大批修复插件丢失

- `plugin_manager.smx` 升级至 `1.2.1`：修复模式切换与自动加载期间在多 tick 追帧下连续塞入卸载/加载命令触发 8KB 命令缓冲区溢出，进而由 `command_buffer` 经 `ServerExecute` 将插件推迟至下一帧卸载，导致 `generalfixes.cfg`（如 `l4d2_ai_damagefix`、`l4d_skip_intro`、`l4d2_melee_damage_control`、`l4d2lib` 及依赖它们的插件）被跳过并随后卸载的问题。
- 卸载与分批加载批次均收紧为每批 16 条，并通过 `Cbuf_Execute` 回执哨兵加 `RequestFrame` 严格按主机帧排空；卸载收尾阶段持续等待直至所有待卸载插件彻底退出后再启动加载或刷新，并附带看门狗与残留重试防卡死。

### 2026年12月15日 修复战役刷特菜单依赖与插件管理器启动顺序防护

- `optional/AnneHappy/spawn_vote_menu.smx` 升级至 `1.0.8`：将 `anne_cvar_shield` 声明改为可选依赖并补充 `LibraryExists` 校验，修复未加载 `anne_cvar_shield.smx` 的战役类模式（如 `coop`、`mutation4`）加载刷特投票菜单时因缺少必选依赖报错失败的问题。
- `plugin_manager.smx` 升级至 `1.2.2`：提前在 `AskPluginLoad2` 初始化分批队列并为 `PM_PrepareMatchRestore`、`PM_ClearStagedCfgs`、`PM_QueueStagedCfg`、`PM_IsStagedExecPending` 补充空句柄防护，避免同步刷新或启动期间 `confoglcompmod.smx` 早于 `plugin_manager.smx` 执行 `OnPluginStart` 时触发 `Invalid Handle 0` 导致启动失败。

### 2026年12月14日 刷特矩阵夹具视线校验与脚本同步

- `disabled/test/anne_nav_wave_matrix.smx` 升级至 `1.4.1`：射线可见性校验与引擎、`infected_control` 及 `anne_spawn_accel` 对齐，改为使用 `MASK_L4D_VISION`、过滤普通感染者与 Witch，并按生还者 `m_fog.end` / `env_fog_controller` 雾距截断；`L4D2_IsVisibleToPlayer` 修正为传入 `VIS_MODIFIERS=7` 并同时校验头部与胸部，消除重雾官图上 `engineMask=0` 的假阳性违例。
- `scripts/run_nav_wave_matrix.py`：`TEST_CVARS` 同步固定生产开关 `inf_spawn_accel_native_safety "1"`（对无该 ConVar 的旧版插件自动跳过），确保默认压测与看守狗重启恢复后均走原生安全校验路径。

### 2026年12月15日 修复换图、过关与切模式阶段的扩展及多人插件炸服隐患

- `anne_spawn_accel.ext`（`1.7.1`）：新增 `IServerGameDLL::LevelShutdown` 与 `LevelInit` 钩子，在换图销毁前与新图初始化前统一停止后台线程并清空 `CNavArea*` 元数据、路网图、距离场与路径缓存；`IsNavMetadataLive` 补充首/中/尾 `CNavArea*` 指针校验，并在 `RefreshBlockedSnapshot` 入口强制复检，消除同图重载或切模式卸载 `infected_control` 时的悬空指针段错误。
- `anne_nextbot.ext`（`1.4.1`）：新增 `IServerGameDLL::LevelShutdown` 钩子，并在 `LevelShutdown` 与 `LevelInit` 同步清空 `g_BotCache`、`g_PathSnapshots` 及活动路径/重入状态，防止跨图残留失效 `INextBot*` 指针。
- `duoren/l4d2_survivor_set_manager.smx`（`1.0.1`）：补齐 `OnMapEnd` 重置 `g_bMapReady` 并支持迟加载；在 `OnMapStart` 之前的预缓存阶段不再用上一张图或强制 `2` 覆盖 `GetSurvivorSet`/`FastGetSurvivorSet`，同时将两处静态函数 Detour 调用约定由 `THISCALL` 修正为 `CDECL`。
- `duoren/l4d2_restart_equipment_manager.smx`（`1.0.1`）：补齐 `TRF_PlayerSaveData_Restore_Pre` 中 `pData` 空指针检查及玩家有效性与 `pThis` 防护，新增 `OnMapEnd` 清理残留的 `KeyValues*` 原始指针与重启标志，防止过关/换图或卸载时解引用失效地址。
- `duoren/l4d2_survivor_identity_manager.smx`、`All_round_survivor_identity_select.smx`、`l4d2_survivor_identity_setleast.smx`：补齐全部 `SetEntityModel` 调用前的 `IsModelPrecached`/`PrecacheModel` 防护，避免换图角色同步时触发 `UTIL_SetModel` → `Sys_Error`。
- `duoren/l4d_forcefinalestart_fix.smx`、`l4d2_cameo_isolation.smx`、`l4d2_survivor_slot_mirror.smx`：补齐 `OnMapEnd` 清理缓存的 `CNavArea*` 数组（加地图代次防旧帧回调）与临时 Detour 状态，并统一 `CTerrorPlayer::GetPlayerByCharacter`（`ReturnType_CBaseEntity`）和 `CTerrorPlayer::InputTeleportToSurvivorPosition`（`HookParamType_ObjectPtr`）的跨插件共享 Detour 签名。

### 2026年12月15日 放宽特感刷点限制

- 普通刷特和卡位传送恢复按三维距离判断高台刷点，取消脚下中心支撑和同层导航的额外检查。导航查找范围恢复到 120 单位，导演兜底不再额外寻路。生成和传送仍使用通过视线、碰撞和伤害区域检查的贴地坐标。

### 2026年12月15日 收敛 AI Jockey 高跳起扑并补齐被推后非技能 jumpcap 拦截

- `optional/AnneHappy/ai_jockey_2.smx`（`2026.12.15.1`）：
  - 收敛高跳起扑（`ACTION_JUMP_HIGH`）：新增水平距离 `>= 130u`、高度优势 `<= 32u`、头顶 `56u` 实体净空及冷却/视野就绪校验；将人工抬仰角从 `-20° ~ -35°` 压低至 `-10° ~ -18°`，起跳前水平速度收敛至标准跑速 `275`，避免贴脸高抛砸头导致空中难以推掉。
  - 补齐 AI Jockey 被推后的非技能 `jumpcap` 拦截：按 `l4d2_si_ability` 挂接 `CLeap::OnTouch`（缺失时优雅降级至 `L4D2_OnJockeyRide`），在 `ai_JockeyShovedCooldown` 抑制期内剥离 `IN_ATTACK`/`IN_JUMP` 并拦截所有接触骑乘，在 `max(ai_JockeyShovedCooldown, l4d2_jumpcap_block_time)`（默认 `3.0` 秒）内拦截非技能空中接触骑乘（`!m_isLeaping`）并禁止踩在生还者头顶直接发动 `CLeap`；垂直正上方被推时改按推击者水平朝向武装撤离方向，修复推中高扑 Jockey 后其停在头顶或硬直结束立刻非技能秒控的问题。
- `fixes/l4d_fix_shove_duration.smx`（`1.1`）：补齐 `L4D2_OnJockeyRide_PostHandled` 回调，确保 `L4D2_OnJockeyRide` 被其他插件拦截时同样还原 `m_shovingTimer` 偏移，防止生还者推击计时器偏移泄漏。

### 2026年12月15日 修复管理员强改重复角色导致 HUD/模型错乱与第一人称手模不刷新

- `duoren/All_round_survivor_identity_select.smx`：
  - 收紧管理员 `!csc` / `!admin` 改角色菜单规则，使其与玩家规则一致：遵守 `All_round_identity_repeat`（目标角色已被占用时改为与占用者互换，禁止强行制造多名相同角色导致左下角 HUD 错乱或血条消失）、遵守 `All_round_csm_safearea_only` 安全区限制与目标安全状态校验、禁止非 Root 管理员在旁观或感染者阵营操作生还者、遵守跨代权限且避免把受限跨代角色转嫁给非管理员、同级管理员免疫判定由 `>=` 收紧为严格 `>`、关闭改后自动循环弹窗并补齐 `LogAction` 审计日志。
  - 修复换角后武器重装与 `optional/l4d2_pickup.smx` 的同帧冲突：当前手持武器改为下一帧清空 `m_hActiveWeapon` 后再重装部署，避免 `l4d2_pickup` 的同帧切枪锁拦截 `SetViewModel()` 导致第一人称手臂停留在旧角色。
  - 换角写入 `m_survivorCharacter` 改为标准 4 字节宽度，并在换角时主动释放 `l4d2_survivor_identity_manager` 的新生儿角色保留锁。
- `duoren/l4d2_survivor_identity_manager.smx`：修复 `Hook_SetCharacter_Post` 在新生儿安全网改写 `m_survivorCharacter` 时遗漏 `injected = true`（且未排除过关/复活/重开/救援室路径）导致身份与模型脱节的隐患，并导出 `L4D2_IdentityManager_ReleaseNewChar` 供选角插件释放新生儿锁定。
- `extend/join.smx`：非 PVE / 对抗模式下的 `!csc` 换模同步禁止选择已被其他生还者占用的重复模型、禁止非 Root 管理员从旁观操作、补齐 `LogAction` 审计日志，并同步采用次帧重部署当前武器的方式避免与 `l4d2_pickup.smx` 冲突。

### 2026年12月15日 AI Jockey 骗推与反扑

- Jockey 在追击和突袭时都能骗推。急停时只短暂侧移，拉开距离后即使低速或丢失视野也会重置本轮选择。被推冷却和骗推期间禁止原生起扑。插件卸载只解除自身施加的冻结。
- 空推按实际挥推时长和冷却判断，推中其他特感也算命中。骗推结束后，Jockey 可在 0.35 秒内对原目标重试反扑，要求目标可见、可骑且技能就绪。共享协同信号排除环境伤害、普通友伤和生还者投掷的胆汁。
- 普通连跳按当前水平速度和难度加速，不再强制补到 275。

### 2026年12月15日 `anne_fixes` 1.3.0 修复推击队友解救 Jockey 遗漏与 100-tick 点按右键滞后补偿失效

- `anne_fixes.ext` 升级至 `1.3.0`（同步更新 `anne_fixes.games.txt`、`anne_fixes.ext.2.l4d2.so` 与 `docs/anne_fixes.md`），新增两项默认常驻、支持运行期热切换的引擎层推击修复，不改动 `z_gun_survivor_friend_push 0` 或 AI Jockey 硬直范围：
  - **推击队友转发解救 Jockey**（`anne_fixes_jockey_shove_rescue`，默认 `1`）：通过 `CTerrorWeapon::OnHit` 与 `CTerrorWeapon::TestSwingCollision` 双层原生 Detour，补齐原版引擎在 `z_gun_survivor_friend_push 0` 提前返回前遗漏 `m_jockeyAttacker` 转发，以及队友腾空（`GetGroundEntity() == NULL`）、偏离准星超 `18.2°`（`dot < 0.95`）或手持药丸/肾上腺素（`CBaseBeltItem::OnHit` 遇队友直接返回 `false`）导致无法通过队友身体推掉骑乘 Jockey 的问题；转发经虚表调用 `weapon->OnHit(tr, vecDir, true)` 完整触发 `OnStunned -> OnRideEnded`、`OnShovedBySurvivor` 与全部 `Left4DHooks` / SourceMod 插件转发，且不改变原扫掠中止返回值。
  - **100-tick 点按右键推击滞后补偿延续**（`anne_fixes_shove_lagcomp`，默认 `1`）：通过 `CTerrorWeapon::DoSwing` 与 `CTerrorPlayer::WantsLagCompensationOnEntity` 原生 Detour，修复 100-tick 服务器下点按 M2 在松键 `5 ticks`（`50ms`）后滞后补偿提前失效（尚未扫掠至准星中心 `100ms`）的问题；仅在存活生还者执行 `DoSwing()` 栈帧内对已松开按键的只读 `CUserCmd` 副本补齐 `IN_ATTACK2`，同时完整保留原版引擎对骑乘态 `m_jockeyVictim != NULL` 的排除保护，离开 `DoSwing()` 立即还原，并在 `sm_anne_fixes_status` 中输出对应状态与命中计数。

### 2026年12月16日 降低 AI 特感爬梯速度

- 普通 AI 特感被生还者看见时及随后的 3 秒冷却期内，默认爬梯速度从 3.2 倍降至 2.5 倍。未被看见且冷却结束时，从 10 倍降至 4 倍。AI Tank 改用独立参数 `l4d2_ladder_boost_tank_multiplier`，默认仍为 3.2 倍。

### 2026年12月16日 拾取副武器时的自动切换设置

- 选好出门近战后，可以选择拾取近战、普通手枪或马格南时是否自动切换。已设置出门武器的玩家默认继续使用当前武器，也可用 `!secondary` 更改。选择会保存在 RPG 数据库中，使用同一数据库的服务器共享此设置。未设置或已取消出门武器时，沿用本服原有偏好。

### 2026年12月17日 恢复 Jockey 空中扑击速度为原版默认值

- 将 `addons/sourcemod/configs/AnneHappy/dynamic_ai_difficulty.cfg` 全 6 档难度（原 `700~900`）与 `cfg/vote/hard_on.cfg` 中的 `jockey_pounce_air_speed` 统一回调为 L4D2 原版默认值 `700`，减少高速飞扑下因网络延迟与插值造成的提前吸附乘骑体感。

### 2026年12月17日 Anne 模式保留防滥用插件并增加 AI 特感推击延迟宽容

- `fixes/l4d_fix_shove_duration.smx`（`1.2`）：新增 `l4d_shove_duration_bot_max_grace`（默认 `0.0`，对抗/ZoneMod 不受影响），开启时仅在真人生还者面对 0 延迟 AI Hunter/Jockey 接触瞬间，按 `min(Ping, 100ms) / 2 + min(Lerp, 50ms)`（且受该参数封顶）适度延展 `IsShoving()` 判定窗，并按玩家独立记录偏移量确保 `_Post`/`_PostHandled` 精确还原。
- `fixes/l4d2_no_post_jockey_deadstops.smx`（`1.1`）：新增 `l4d2_post_jockey_bot_grace`（默认 `0.0`）与 `l4d2_post_jockey_bot_fov`（默认 `60.0`），开启时仅当真人生还者被骑前正视来袭 AI Jockey（视角在设定半角内），在 `min(min(Ping, 100ms) / 2 + min(Lerp, 50ms), l4d2_post_jockey_bot_grace)` 的极短窗口内放行已在扫掠的推击或刚抵达且未处于推击冷却的新按 `IN_ATTACK2`（通过 `L4D2_Jockey_EndRide` + `CTerrorPlayer::OnShovedBySurvivor` 完整解控、触发推击硬直与冷却并消耗本次推击惩罚），同时继续严格封堵背身/侧身和长按近战连推自救。
- `cfg/cfgogl/annehappy/shared_plugins.cfg` 与 `addons/sourcemod/configs/confogl_untracked_cvar_resets.txt`：在全部 7 个 Anne 模式继续保留加载两项插件的前提下，设置 `l4d_shove_duration_bot_max_grace 0.10`、`l4d2_post_jockey_bot_grace 0.10`、`l4d2_post_jockey_bot_fov 60.0`，并纳入切模式自动复位清单。

### 2026年12月17日 修复 Smoker 拉人频繁断舌与铁丝网/细柱误拦截

- `optional/AnneHappy/l4d_air_abilities_patch.smx`：移除 `CTongue::UpdateBend` 持续拉扯阶段的每帧直线强断逻辑，恢复原版舌头绕弯与高台拉人机制，拉住后的折点与关门断舌交回引擎及 `fixes/l4d_tongue_bend_fix.smx` 处理。
- 保留 `L4D_OnGrabWithTongue` 命中瞬间的防隔墙抓取校验，并将射线掩码由 `MASK_SOLID` 调整为 `CONTENTS_SOLID | CONTENTS_MOVEABLE | CONTENTS_WINDOW`（不再把 `CONTENTS_GRATE` 铁丝网/护栏视为实心墙），过滤空气墙、武器、投射物与碎片等非阻挡实体，同时补充受害者左右肩（±12u）与头部侧向（±8u）多点采样，避免细柱、栏杆、蹲姿或墙角露身时误吞舌头。

### 2026年12月18日 修复开局配置回调提前预缓存导致的崩服问题

- `duoren/All_round_survivor_identity_select.smx` 与 `extend/join.smx`：新增 `g_bMapStarted`（`OnMapStart` 置位、`OnMapEnd` 清零），防护 `OnConfigsExecuted` 与选角 ConVar 变更回调在 `CServerGameDLL::GameInit` 阶段（`LevelInit` / `OnMapStart` 尚未创建 `modelprecache` 字符串表前）提前调用 `PrecacheModel` 或查询任务配置而触发 `Host_Error` 崩服。
- `duoren/l4d2_cameo_isolation.smx`（`1.0.4`）：同样补齐 `g_bMapStarted` 守卫，在地图尚未进入 `OnMapStart` 时跳过 `OnConfigsExecuted`、`Frame_DetectCameoMap`、`Frame_CleanStartPositions` 与 `GetMapSurvivorSet`，避免过早调用 `L4D2_GetSurvivorSetMap` / `L4D_IsMissionFinalMap` 触发异常。

### 2026年12月18日 全局常驻速率控制、战役模式带宽分级限制与中转旁观限速

- `specrates.smx`（`2.0-coop-bandwidth-relay`）：由 `optional/` 迁至插件根目录并加入 `cfg/sharedplugins.cfg` 全局常驻加载（覆盖全部模式及无 MatchMode 原版大厅），移除各模式 `shared_plugins.cfg` 中的重复加载。
- 全部 PvE 战役模式（原版大厅、Anne 战役/写实/绝境、纯净系 `pure*`、Not0721 系列）对局内按积分与权限分级限速：非管理员 `< 10w` 分 `30tick`（`rate 30000`）、`10w ~ 100w` 分 `60tick`（`rate 60000`）、`≥ 100w` 分 `100tick`（`rate 100000`）；Anne 系列与传统对抗模式非管理员保持 `100tick`；全部模式管理员均为 `128tick`（`rate 128000`），同时同步下调服务器全局 `sv_minrate` 底限并在模式卸载/插件卸载时还原。
- 战役模式不再加载 `optional/AnneHappy/l4d2_npc_manager.smx`（移除了 `coop`、`mutation4`、`purecoop` 对应插件行及 `purecoop.cfg` 中的 `nb_uf_*`），改由 `specrates.smx` 统一按对局中真实玩家动态调整 `nb_update_frequency`：仅当对局内存在管理员或积分 `≥ 10w` 的玩家时设为 `0.024`，否则（含高分/管理员仅在旁观席或空服）恢复引擎默认值 `0.1`；Anne 系列模式保持原有 `l4d2_npc_manager.smx` 配置不变。
- 新增中转入口旁观限速联动：经 `Anne-compressor` 中转入口连接的非管理员旁观者统一限制为 `30tick`（`rate 10000`），管理员不受限制；同时修复 `!specrates` 仅限旁观席使用并尊重强制旁观与中转限速规则，补齐 6 语翻译。

### 2026年12月18日 SourceBans++ 支持 IP 网段封禁与 Lilac 瞄准封禁策略收紧

- `extend/sbpp_main.smx` 与 `extend/sbpp_checker.smx`：IP 封禁校验（连接拦截、封禁日志写入与历史查询）支持按 `ip IN (精确IP, /24 C段, /16 B段)` 走索引匹配，兼容单 IP 与 `/24`、`/16` 网段封禁；`sm_banip` 支持直接传入 `/24`、`/16` 或 `a.b.c.*` 并自动规范化入库，同时修复原 16 字节缓冲截断 CIDR 字符串的问题。
- `extend/lilac.smx` 与 `cfg/sourcemod/lilac_config.cfg`：基于近 180 天线上回放数据收紧自动封禁阈值，在继续保留 `lilac_aimbot_single_evidence 0`（不因单一 `Angle-Repeat` 误封近距离急转身玩家）的前提下，将 `lilac_aimbot` 默认值由 `8` 降至 `5`、`lilac_aimlock` 默认值由 `10` 降至 `6`，新增 `lilac_aimbot_weak_snap_ban`（默认 `8`，10 分钟内连续同时命中 `Aim-Snap + Aim-Snap2` 即触发自瞄封禁），将非法变量（`CHEAT_CONVAR`）的默认封禁时长改为 1 个月（`43200` 分钟），并同步将 `cfg/sourcemod/lilac_config.cfg` 纳入仓库统一管理。

### 2026年12月18日 SteamID 未验证阶段默认禁用非必需指令、聊天与语音

- `extend/join.smx`（`1.9.5`）与 `cfg/sharedplugins.cfg`：将 `extend/join.smx` 加载顺序前移至业务插件及 `chatlog.smx` 之前，在保留换图 `userid` 已验证缓存和服务器离线降级保护的基础上，新增全局命令监听（`AddCommandListener("", ...)`）与 `OnClientSayCommand` 双层拦截。SteamID 未验证期间默认仅放行旁观操控及客户端连接/界面必需的引擎命令（`spec_*`、`jointeam 1/spectator`、`vmodenable`、`vban`、`closed_htmlpage`、`menu*` 等；`joingame` 拦截防顶 Bot 并在未分队时平稳切旁观），其余所有控制台/插件指令、聊天及语音均默认禁止（新增可调开关 `join_steam_auth_block_commands`、`join_steam_auth_block_chat`、`join_steam_auth_block_voice`，默认均为 `1`）。
- 临时语音静音通过按位叠加 `VOICE_MUTED` 实现，并在 `player_team` 及 `sv_alltalk` 变更后补位以防被 `SpecListener.smx` 覆盖；验证通过、关闭开关或插件卸载时会自动恢复，且绝不误解 `BaseComm` / `SourceComms` 的正式禁麦。同时将 `join_steam_auth_timeout` 默认超时由 `60` 秒放宽至 `180` 秒（3 分钟）并改为从进入游戏（`OnClientPutInServer`）后起算、不再计入读图加载耗时，为拦截提示增加 3 秒冷却并同步更新 6 语种 `join.phrases.txt` 翻译。

### 2026年12月18日 积分插件新增三方图白名单机制

- `extend/l4d_stats.smx` 与 `addons/sourcemod/configs/l4d_stats_map_whitelist.cfg`：新增可配置的三方图过关积分白名单（`l4d_stats_map_whitelist_enable` 默认 `1`，支持 `l4d_stats_map_whitelist_file` 自定义路径、换图自动热重载以及服务端指令 `sm_stats_reload_map_whitelist` / `sm_stats_check_map_whitelist`），并将官方地图判定由前缀匹配收紧为 57 张 L4D2 官方战役地图精确集合。
- 预置收录 ZoneMod 药抗三方图与 Anne 模式常用三方战役共 287 张地图：白名单内的三方图在普通章节过关（安全屋过关分、不惊动 Witch 分、不用 B 数奖励）及救援关通关时与官方地图享有同等积分资格；非白名单三方图不再发放普通章或救援关的团队过关分（移除此前三方普通章超过 5 分钟放行逻辑），但局内特感击杀、打克、救人等行为分以及地图计时与记录仍照常保留。

### 2026年12月19日 修复切模式 CVar 泄漏、ZoneMod 武器配置标识与退回空闲重载私有插件

- 归档历史 AI 引擎设置插件（11 个 `optional/AnneHappy/ai_versions/*/settings.smx` 及 `scripts/build_anne_ai_archive.py` 模板升级至 `1.1`）：新增 `LGO_OnMatchModeUnloaded()` 在 `confogl_resetcvars` 之前恢复并幂等去重，防止退出模式或切换至 `ZoneMod` 时 `OnPluginEnd()` 把缓存的 Anne 特感/Tank 引擎参数回写覆盖 Confogl 还原值（修复最多 24 项引擎 CVar 永久污染）。
- `optional/AnneHappy/annehappy_dynamic_ai_difficulty.smx`（`2026.08.13.2`）：在 `OnConfigsExecuted()` 增加 Confogl 匹配加载期守卫，推迟至 `LGO_OnMatchModeLoaded()` 之后再应用首轮难度，避免提前改写 `tongue_miss_delay` 等引擎 CVar 污染 Confogl 的进入前基线；同步将缺失的历史 AI 与动态难度引擎 CVar 及 `sgspread_*`（共 42 项）补入 `addons/sourcemod/configs/confogl_untracked_cvar_resets.txt`（共 206 项），并在 `scripts/check_cfgogl_cvar_hygiene.py` 与 `scripts/check_anne_ai_archive.py` 补齐防回归校验。
- `cfg/cfgogl/{zonemod,zonehunters,zoneretro,acemodrv,apex,deadman,eq,neomod,nextmod,pmelite}` 与 `cfg/vote/weapon/{zonemod,AnneHappy,AnneHappyPlus,Coop,ShotgunOnly}.cfg`：为全部竞技模式显式声明 `l4d2_player_attr_db_weapon_config`（消除 `ZoneMod` 武器统计记成 `default` 及被残留 `ZonemodWeapon=0` 误判的问题），并为 `vote/weapon/*.cfg` 补齐 `sm_cvar sgspread_*` 令局内中途切武器配置时霰弹散布立即生效。
- `plugin_manager.smx`（`1.2.3`）：将 `pm_refresh_execcfg` 默认值扩展为 `anne_p.cfg;sourcemod/player_weapon_attrs_autoload.cfg`（文件存在时自动执行），修复 `sm_resetmatch` 退回空闲服后 `optional/AnneHappy/` 私有插件不再自动重载的问题。

### 2026年12月19日 修复 specrates 在切入 Anne 模式时误关 l4d2_npc_manager 导致小僵尸与 Witch 卡顿

- `specrates.smx`（`2.0.1-coop-bandwidth-relay`）：接入 `PM_IsStagedExecPending()` 与 `confogl_match_reloaded` / `confogl_match_change` 及 `LGO_OnMatchModeLoaded()` 后置稳态守卫，防止在 `plugin_manager` 分批加载插件、`confogl.cfg` 尚未切到 `versus` 前把加载中的 Anne 系列模式误判为 PvE 战役而强行设置 `nb_uf_onoff 0` 与 `nb_update_frequency 0.1`；同时记录本插件修改前的 `nb_uf_onoff` 与 `nb_update_frequency`，在退出战役限速策略、切入非战役模式或插件卸载时自动回调恢复（且不覆盖外部模式配置显式写入的新值）。
- `cfg/cfgogl/{annehappy,annehappy_hardcore,annehappy_shotgun,alone,hunters,allcharger,witchparty}/shared_settings.cfg`：为全部 7 个 Anne 系列模式显式补齐 `confogl_addcvar nb_uf_onoff 1`，确保 `l4d2_npc_manager.smx` 的分类型更新频率调度始终生效。

### 2026年12月19日 标准 Anne 武器微调（增强 Uzi 与木喷）

- Uzi 基础伤害从 25 提高到 26，移动最大散布从 1.35 降至 1.15，对 Tank 伤害倍率从 0.8736 回调至 0.89，补齐跑打手感、对特感与对 Tank 输出短板。
- 木喷纵横弹丸散布（`scatterpitch` / `scatteryaw`）从 2.50 收紧至 2.25，改善 0–160u 贴脸一枪秒杀稳定性；对 Tank 伤害倍率同步从 0.85 微调至 0.82 以避免打克输出溢出。消音冲锋枪、MP5、铁喷及 Anne+ 武器不变。

### 2026年12月19日 修复 specrates 切模式和换队后的速率异常

- `specrates.smx`（`2.0.2-coop-bandwidth-relay`）等待模式配置完成后统一刷新个人速率上下限，切换期间暂停手动调速。写实对抗和团队写实对抗沿用对抗档。卸载时还原服务器及个人速率上下限，并恢复插件接管的 NextBot 设置。
- 换队后优先更新 `rate`，只写入有偏差的字段。换档后下一帧复查，仍有偏差时在冷却后再检查一次。
- 战役低于 10 万分的玩家仍用 30 档，`rate` 从 30000 提至 60000 B/s，为尸潮等大快照预留带宽。战役其他分档、AnneHappy 系列、对抗和旁观档位保持不变。

### 2026年12月20日 修复 `!setch` 自定义称号参数解析、颜色标签裸露与 UTF-8 截断问题

- `extend/rpg.smx`：`!setch` / `sm_setch` 改为使用 `GetCmdArgString` 读取完整称号内容，不再因 `args != 1` 拒绝包含空格、符号（`{}()':`）或中英文引号的输入，并自动剥离外层成对中英文引号、拦截非法控制字符、限制上限为 24 字节（约 8 个汉字）以避免多字节 UTF-8 被截断后入库失败或显示乱码。
- 将 `!setch` / `!unsetch` 中原样输出 `{lightgreen}` 的 `ReplyToCommand` 全部改为 `CReplyToCommand` 并接入 6 语种翻译（`rpg.phrases.txt`），同时放大 `SetTags` 聊天称号格式化缓冲并补齐数据库加载与 `l4d_stats` 积分就绪检查，避免未加载完成时误清或误拒称号。

### 2026年12月20日 修复无字典三方图与大基线图触发 SendServerInfo Scenes 字符串表溢出崩溃

- `anne_fixes.ext.2.l4d2.so`（`1.4.0`）：新增 Linux 引擎层独立修复 `anne_fixes_serverinfo_split`（默认开启，支持运行期热切 `0` 回退）。在 `CBaseClient::SendServerInfo()` 与 `SVC_CreateStringTable::WriteToBuffer()` 路径上，当待写入的字符串表基线加上 4 KB 余量即将超过单包 `228,000 B`（`NET_MAX_PAYLOAD`）上限时，先将已写入数据按严格顺序刷入 `CNetChan` 可靠分片队列（`FRAG_NORMAL_STREAM`）并清空复用缓冲区，从引擎层根治 `Host_Error: Overflow error writing string table baseline Scenes` 崩服（覆盖缺失 `stringtable_dictionary.dct` 的三方图如 `l4d2_ic_2_1`、`l4d2_ic2_2`、`PR2_Park_F` 以及官图 `c5m1_waterfront_sndscape`），且保持原版客户端 100% 兼容。
- `sm_anne_fixes_status` 新增 `serverinfo_split` 状态与统计计数（`ready`、`detours`、`calls`、`clients`、`flushes`、`maxMsg`），并同步更新 `anne_fixes.games.txt` 与 `docs/anne_fixes.md`。

### 2026年12月20日 修复 specrates 换档复查状态机与服务器基线污染

- `specrates.smx`（`2.0.3-coop-bandwidth-relay`）：拆分下一帧复查与 0.5 秒冷却重试状态机并增加档位代数校验，使换档后的下一帧复查可绕过冷却及时修补漂移（抢在 `ratemonitor` 0.1 秒换队检查前生效）、不再吞掉显式强制更新，并修复冷却重试标记永久卡死的问题；同时恢复 `CaptureBaselineNetVars` 与 `OnServerRateCvarChanged` 对降底限值的防护（兼容实际服务器 tickrate），防止 `!match` / `!rmatch` 期间把 `30` / `10000` 误写为服务器基线，并在 `RestoreServerRateFloor` 中补充空串校验与复查状态清理。

### 2026年12月20日 修复 RPG 副武器切换持久化重连回滚与无库菜单守卫

- `extend/rpg.smx` / `optional/l4d2_pickup.smx`：`SaveSecondarySwitch` 改为先尝试非阻塞重连 `ConnectDB(false)` 再检查列可用性，SQL 保存失败时按写入代数回滚内存状态并在断连错误时释放失效句柄；数据库或字段不可用时不再触发 `L4D_RPG_OnStartingWeaponSelected` 弹出注定失败的切换菜单，仍保持有出门武器时默认不自动切换副武器的行为。

### 2026年12月20日 修复 ai_jockey_2 卸载残留自定义行为与高处反扑俯角

- `optional/AnneHappy/ai_jockey_2.smx`（`2026.12.20.1`）：为自定义 `AnneJockeyBait` 行为挂接 `OnCommandResume`（以 `NULL_STRING` 原因返回 `TryDone(RESULT_CRITICAL)`），配合 `OnPluginEnd` 的 `BOT_CMD_RESET` 与热载孤儿行为回收确保插件卸载后不会遗留挂起状态；同时将反扑瞄准改为基于双眼坐标并压平居高临下时的向下俯角，避免贴坡/高处反扑陡俯砸地。

### 2026年12月20日 为 l4d2_ai_ladder_boost 调试输出补充 Tank 爬梯倍率与多语言翻译

- `optional/AnneHappy/l4d2_ai_ladder_boost.smx`：`sm_ladder_debug` 输出补充 `Tank multiplier`（`l4d2_ladder_boost_tank_multiplier`）显示。

### 2026年12月20日 关闭 Jockey 骑乘后事后宽容并提升接触前推击延迟宽容

- `fixes/l4d_fix_shove_duration.smx`（`1.4.1`）：针对 0 延迟 AI Hunter/Jockey，将真人生还者的接触前 `IsShoving()` 延迟宽容由 `min(RTT, 100ms)/2 + min(Lerp, 50ms)` 调整为完整 `min(RTT, 150ms) + min(Lerp, 100ms)`，新增基础保底宽容 `l4d_shove_duration_bot_base_grace`（默认 `0.0`，对抗/ZoneMod 不受影响），将 `l4d_shove_duration_bot_max_grace` 可配上限放宽至 `0.30`（按 `min(base + RTT + Lerp, max)` 计算），并在启动时显式 `SetBounds` 以支持热重载即时更新上限。
- `cfg/cfgogl/annehappy/shared_plugins.cfg` 与 `addons/sourcemod/configs/confogl_untracked_cvar_resets.txt`：将 `l4d2_post_jockey_bot_grace` 回调为 `0.0` 以彻底消除推击 AI Jockey 时“先判被控再自救”的割裂体感，同时设置 `l4d_shove_duration_bot_base_grace 0.08`、`l4d_shove_duration_bot_max_grace 0.20`（典型 40~50ms Ping / 10ms Lerp 玩家总 `IsShoving()` 窗口为 `0.33~0.34s`，高延迟封顶 `0.40s`），并将新增 ConVar 纳入切模式自动复位清单。

### 2026年12月20日 修复 l4d_stats 中 Jockey 自救误计救人分与聊天提示

- `extend/l4d_stats.smx`：`event_JockeyRelease` 补充 `Rescuer != Victim` 校验，禁止生还者从 Jockey 控制下自救时误计 `save_jockey_ride` / `award_jockey` 救人分并弹出救下自己的聊天提示。

### 2026年12月20日 新增诱敌黑板接口与 Hunter/Smoker 外圈发声游走、修复 Hunter 背后扑并恢复蹲伏低吼

- `optional/AnneHappy/anne_ai_blackboard.smx`（`1.0.2`）、`ai_hunter_2.smx`、`ai_smoker3.smx`：新增 Anti-Bait 诱敌状态共享黑板接口（`AnneAI_SetLureState`、`AnneAI_ClearAllLure`、`AnneAI_IsLureActive`）并实现 Hunter/Smoker 在诱敌期间的外围游走与定时发声逻辑，供刷特诱敌阶段协同调用。
- `cfg/cfgogl/{annehappy,annehappy_hardcore,annehappy_shotgun,alone,hunters}/shared_cvars.cfg` 与 `ai_hunter_2.smx`：Anne 系模式将 `z_pounce_silence_range` 由 `999999` 回调至引擎默认值 `500`，恢复蹲伏 Hunter 的正常低吼声音提示（对抗/ZoneMod 配置不变）。
- `optional/AnneHappy/ai_hunter_2.smx`：修复 AI Hunter 背后/侧背盲扑——源码中 `ai_hunter_back_vision` 默认值由 `25` 改为 `0`，推击规避后撤的完整 `0.45s` 窗口内全程屏蔽扑击输入（原仅屏蔽前 `0.22s`），并在注入 `IN_ATTACK` 或改写 `m_queuedLunge` 轨迹向量时同步对齐 Hunter 朝向（保留正常反墙扑 `z_lunge_reflect`）。

### 2026年12月20日 停刷改 Hunter/Smoker 诱敌声东击西并使刷点池回归 `MASK_PLAYERSOLID`

- `optional/AnneHappy/infected_control.smx`、`anne_ai_blackboard.smx`（`1.0.2`）、`ai_hunter_2.smx`、`ai_smoker3.smx`：取消反卡点（Anti-Bait）无限静默停刷，改为默认启用的 Hunter/Smoker 外圈发声诱敌机制（`inf_antibait_lure_enable 1`、`inf_antibait_lure_timeout 8.0`）。生还者原地抱团卡点到点时，先派出 `ceil(l4d_infected_limit / 4)` 只 Hunter/Smoker 在外围游走发声施压（受剩余 Hunter/Smoker 职业上限与至少保留 1 个主波名额约束；全牛或特感上限 ≤1 时跳过诱敌直接正常放波，绝不无限停刷）；诱敌特感在诱敌期豁免不可见超时传送，一旦生还者破阵拉散、推进、减员/受控、击伤/击杀/被诱敌特感控住或到达 `8.0s` 上限，立即放行本波剩余特感且不超总上限与波次职业上限。
- `optional/AnneHappy/infected_control.smx` 与 `anne_spawn_accel`（`1.7.2`）：落点与卡模检测恢复 `MASK_PLAYERSOLID`（重新拦截 `CONTENTS_PLAYERCLIP` 屋顶/高台空气墙与剪辑顶面落点）并恢复 `env_player_blocker` 阻挡判定，使刷点池回归 12 月前 `26-08` 口径以抑制非预期屋顶空降，同时完整保留 12 月全部性能优化、单帧单刷节流、36u 最大落差上限、深水拦截及高台评分/连跳逻辑。

### 2026年12月22日 修复 l4d_stats 中 Charger 自救误计救人分与聊天提示

- `extend/l4d_stats.smx`：`event_ChargerKilled` 补充 `CarryVictim != Killer` 与 `PummelVictim != Killer` 校验，禁止生还者从 Charger 冲撞携带或捶地控制下自救时误计 `l4d_stats_chargercarry` / `l4d_stats_chargerplummel` 救人分与 `award_charger`（刀牛秒杀同时触发携带自救时仅保留 `l4d_stats_matador` / `award_matador`，不再叠加救人分），并消除捶地自救误弹救人提示；同时将捶地解救队友的聊天播报改为直接显示被救队友昵称，并在击杀与状态切换时清理 Charger 控人状态及校验客户端索引边界。

### 2026年12月22日 标准 Anne 枪械按实战遥测与 `1.6°` 真人瞄准抖动模型重定强度与分工

- `cfg/vote/weapon/AnneHappy.cfg`：结合近 14 天实战遥测、`1.6°` 真人瞄准抖动（跑打 `2.0°`）与 Linux 双环固定散射汇编机制，重新调整标准 Anne 五把一级主武器，明确各枪距离、姿态与装填节奏分工。
- 消音冲锋枪：`damage` 保持 30（0–191u 引擎截断实伤 ≥28，完整覆盖近 5 米接扑圈的 9 枪秒杀 250 HP 特感断点）、`range` 1800 → 1750、`gainrange` 400 → 330、`rangemod` 0.87 → 0.835、`minstandspread` 0.80 → 0.82、`minduckspread` 0.55 → 0.56、`maxmovespread` 1.70 → 1.62、`reloadduration` 1.82 → 1.98、`tankdamagemult` 0.8217 → 0.835；统治 0–250u 近战爆发并在 300u 以外干净交棒。
- Uzi：`damage` 保持 26（0–168u 保持截断 25 伤害，保住 2 枪 Boomer / 4 枪 Spitter / 10 枪 250 HP 特感阈值）、`rangemod` 0.95 → 0.89、`minstandspread` 0.72 → 0.82、`minduckspread` 0.45 → 0.58、`maxmovespread` 1.15 → 1.24、`spreadpershot` 0.13 → 0.14、`reloadduration` 1.70 → 1.78、`tankdamagemult` 0.89 → 0.875；领跑 250u+ 跑打机动与最快换弹。
- MP5：`damage` 保持 31、`cycletime` 保持 0.073、`rangemod` 0.93 → 0.915、`reloadduration` 2.60 → 2.70、`minstandspread` 0.48 → 0.50、`minduckspread` 0.27 → 0.30、`spreadpershot` 0.15 → 0.145、`spreaddecay` 6.0 → 5.5、`tankdamagemult` 0.8613 → 0.82；去掉被 `1.6°` 手抖稀释的溢出初扩，改以实伤保伤与换弹节奏在 `1.6°` 真人视角下实现 300–800u 站立/蹲伏持续输出全程领先 Uzi。
- 木喷：保持 20 颗弹丸，`damage` 17 → 19、`scatterpitch/scatteryaw` 2.25 → 1.98、`rangemod` 0.72 → 0.55、`reloaddurationmult` 0.75 → 0.74、`tankdamagemult` 0.82 → 0.79；收紧外圈散射使 0–220u 近战单喷与持续输出高出铁喷约 8%–10%，装填比铁喷快 10.8%，230u 以外交棒给铁喷。
- 铁喷：`damage` 21 → 20、`bullets` 14 → 15（外圈由 5 颗补为正六边形对称 6 颗以降低大空隙漏弹方差）、`scatterpitch/scatteryaw` 1.75 → 1.72、`rangemod` 0.79 → 0.80、`reloaddurationmult` 0.84 → 0.82、`tankdamagemult` 0.85 → 0.83；全距离单喷实伤与持续输出均优于现服 12/19 版本，稳固 230u 以外的中远距控场定位。AnneHappyPlus 配置保持不变。

### 2026年12月22日 修复电锯掉落与旋转门推人悬垂指针崩服并加固回合重启实体回收

- `anne_fixes`（`1.5.0`）：新增 `anne_fixes_chainsaw_drop_guard`（默认 `1`），在 `CChainsaw::Drop` 执行前后调用引擎 `CChainsaw::UpdateOwnerAndViewmodel()` 从安全句柄 `m_hOwner` 刷新并清零 `m_pPlayer` / `m_pViewModel`，修复前任持有人退服或临时 Bot 销毁后、未切出电锯再次掉落时在 `RumbleEffect` 中解引用悬垂玩家指针导致的 `SIGSEGV` 崩服；新增 `anne_fixes_tracelist_guard`（默认 `1`），在 `CGameMovement::ProcessMovement` 退出时立即 `Reset()` `m_pTraceListData` 并在 `CTerrorGameMovement::UnblockPusher` 期间屏蔽残留碰撞列表，修复旋转门/移动实体推人时误复用已销毁实体的悬垂裸指针崩溃。
- `extend/anne_entity_cleaner.smx`（`1.2.0`）、`extend/fornite_l4d.smx`、`extend/l4d_hats.smx`：修复舞蹈插件 `info_target` 音源实体在提前返回、重复触发、空音频名与 `round_end` 时的跨回合泄漏（`info_target` 属于引擎 `s_TerrorPreserveEnts`，原逻辑在 `CleanUpMap()` 时不会被引擎回收），补齐帽子插件在高实体水位创建失败分支对临时 `info_target` 的清理，并在 `anne_entity_cleaner` 的 `round_end` 阶段立即回收已确认无主且非地图原生的追踪光柱、普感尸体与掉落武器，缓解 `c6m1_riverbank` 等高密度地图团灭重启时的 `ED_Alloc: no free edicts` 崩溃。

### 2026年12月25日 整理独立仓库文档体系、数据库完整基线与扩展重复目录清理

- 重构主 `README.md`（中文）与 `README.en.md`（英文），补充 `docs/database.md`（完整 `database.sql` 初始化、`databases.cfg` 分库规范与 `anne_db` 连接中枢说明）、`docs/dedicated_server_install.md`（Linux 独立服务器搭建指南）、游戏内投票与版本化特感 AI 归档说明、Stripper `zonemod_anne` 与第三方地图 Nav 适配规范及配套开源项目索引，并修复 `docs/ai_tank3_3d.html` 失效链接。
- 统一以根目录完整 `database.sql` 作为唯一数据库表结构基线，移除冗余的 `database/migrations/` 历史增量迁移脚本目录，并清理 `extensions/anne_spawn_accel/anne_spawn_accel/` 下嵌套的重复旧源码副本。

### 2026年12月25日 六特感纯按键连跳与残留写速清理

- AI 口水、胖子、舌头、猴子、牛和 Tank 普通连跳时保留起跳惯性，按实测速度配合转头和 A/D 侧移，由引擎计算空中增速。难度影响摆幅、换向节奏和按键与转头的配合。原推力参数改为每跳增速上限，仍受职业限速、首跳比例和牛的转角限制。舌头和猴子的首跳比例默认 100%。
- 开阔地连续起跳时交替选择左右落点，下降时根据实际横移收回横速。起跳前检查障碍、坡面和落脚处，侧跳受阻时尝试直跳，两条路线都不安全时保留惯性。Tank 会沿复核通过的追击方向回正，路线失效时停止本跳的主动摆动，被绕后时可刹车并落地转身。扑跃、冲锋和各档空中技能规则不变。
- Tank 经过导航点时会继续检查前方可达的地面，减少落地断跳。直追时调整小幅摆头节奏，沿上坡提前接地时复核坡度和支撑。遇到跳跃空间不足的低顶会改为跑动，出棚后路线安全再起跳。
- Tank 在安全路线起跳时就开始配合转头和 A/D 侧移，按收腿、站起和空中摩擦调整角度，下降时收回横速。难度仍影响换向节奏与落点宽度。每跳增速额度和引擎参数不变。
- 后跳先按键后撤，最多尝试 0.4 秒。确认已向后移动、脚下和落点安全后才起跳。
- 统一优化 `ai_boomer_3`、`ai_spitter_3`、`ai_smoker3`、`ai_jockey_2`、`ai_charger3` 与 `ai_tank3` 的纯 PC 键鼠离散连跳系统：拆除旧版非 Tank 的空中早退空滑、换向耗尽停摆与 `vz <= -150` 提前停摆限制，全六职业统一启用连续窄带纯 A/D（`0/±450`）闭环、蹲起 1 帧 `m_flMaxspeed` 延迟补偿、精确最优投影与等速弧线控速；地面助跑与回退走位统一规范为 8 方向离散 `0/±450`，消除默认 `230` 输入对 Charger 与 Jockey 跑速的截断。
- 移除公共 `AIPathMovement_AirInput` 中的 `TeleportEntity` 朝向改写，仅通过 `OnPlayerRunCmd` 命令视角按动态难度分层的拟真转角速度上限（`300–1140°/s`）平滑驱动 `AirMove`，修复 `|delta| > 60°` 整跳死锁并消除眼角污染导致的无视野自噬。
- 全六职业正常开阔起跳统一取消 `IN_DUCK`/`IN_BACK` 并在起跳当帧进入 `AirInput`；接入 `player_jump` 事件确认与空中主动松跳，放宽落地续跳窗并改为超软顶时允许续跳走等速控速（避免落地被地面摩擦硬钳归零）；同步将 `dynamic_ai_difficulty.cfg` 中 Smoker 1–3 档 `ai_smoker3_bhop_min_speed` 由 `260/240/220` 下调至 `180`。
- 清理残留速度写入与冻结回退：移除 `ai_jockey_2` 空推反扑/近身高跳写速与 `MOVETYPE_NONE` 骗推回退（改为纯松键/离散输入，并补齐起扑前同层水平瞄准对齐以防高速连跳歪扑），并将 `ai_tank3` 梯子口/打铁收速及 `ai_charger3` `action_bait=0` 回退走位全部改为纯离散输入与自然摩擦减速。
- 根据 100-tick 实服逐帧日志进一步消除残留掉速瓶颈：首跳初速门槛由 `0.85×m_flMaxspeed` 提高至 `0.97×m_flMaxspeed`（续跳保持 `0.70×`），上调 L4–L5 `sync` 至 `0.90–0.96` 并在 `AirInput` 增加前半球校验与跨 `Reset` 航线保留（彻底消除无视野眼角二次拦截与大偏角反推）；Charger 仅在空中偏航 `> 18°` 时扣减转向速度上限且空中 `enterPathWait` 不再误中断本跳；修复 Boomer 飞过旧航点后连续平飞与 Smoker 有视野横移/撤退时误传无视野导致 0 跳的问题；上调 `dynamic_ai_difficulty.cfg` 中 L4–L6 的 Charger/Tank 单跳额度、Boomer/Spitter/Charger/Tank 首跳比例及 Jockey 中远距起跳距离。
- 完成 L1–L6 全六档纯 PC 键鼠连跳空中效率平滑分级：在 `ai_path_movement.inc` 新增 `AIPathMovement_GetAirGainScale()`（L1–L6 依次为 `0.38/0.54/0.72/0.88/1.00/1.00`，未启用动态难度默认 `0.92`）并同步标定 `AIPathMovement_GetYawRate()`（`300/400/560/840/1020/1140°/s`，默认 `900°/s`），全六档保持 100% 不断链与零空滑发呆，仅靠真实鼠标领跑角精度与拟真转角速度自然拉开速度梯度，L5 极限与 L6 音理均可吃满纯输入物理极限；同步平滑 `dynamic_ai_difficulty.cfg` 中 L1–L4 的首跳比例（`0.65/0.75/0.85/0.95`）与 Charger/Tank/Spitter/Jockey 单跳额度/软顶，并在 `scripts/check_si_bhop_purity.py` 扩展 6 职业 × 6 档全 36 组校准 100-tick 物理回归验证。

### 2026年12月25日 连跳落点安全、Charger 近身与 Tank 拐角修复

- 修复胖子、口水、舌头、猴子和牛起跳时已判定转向目标不安全，空中却仍慢慢转向目标的问题。目标一侧没有安全落点时，本跳保持原来的惯性。Tank 仍在空中重新验路。
- 修复 Charger 在空中进入博弈、锁定或冲锋准备后不再追踪目标的问题。现在会继续用转头和 A/D 侧移转向目标，不增加速度，仍受每跳转角上限限制。
- 修复 Charger 近身但速度不足时，在接近、博弈、锁定和冲锋准备之间反复切换的问题。现在会直接朝目标跑进冲锋距离。面对近战目标时最多直跑 1.5 秒，之后重新博弈。
- 修复 Tank 连跳绕路时冲过拐角再折返的问题。起跳前会沿路线检查预计落点，偏离过大时先跑过拐角再起跳。直线追击不受影响。

### 2026年12月25日 修复退空自动重启定时器被卸载、跨图卸载断链卡死与空服休眠心跳缺失

- `cfg/protectedplugins.cfg` 与 `plugin_manager.smx`（`1.2.4`）将 `linux_auto_restart.smx` 加入受保护常驻列表，修复最后一名玩家退服时 `confogl_off.cfg` 触发 `pm_unload_plugins refresh` 把 `linux_auto_restart.smx` 卸载，从而销毁其刚创建的 30 秒退空自动重启定时器导致空服不重启的问题。
- `plugin_manager.smx`（`1.2.4`）新增 `OnMapEnd` / `OnMapStart` 跨图中断恢复状态机：当 `pm_unload_plugins` 分帧卸载或分帧加载中途遭遇换图（`RequestFrame` 跨图丢失）时，自动重置过渡锁死状态并在新地图开局补跑 `sm plugins load_unlock`、`sm plugins refresh` 与 `pm_refresh_execcfg`，根治服务器永久卡在 30–50 个残缺插件（丢失 `confoglcompmod`、`linux_auto_restart`、`l4d_player_count_unload_mode` 与 `l4d_stats`）的问题。
- `cfg/server.cfg` 新增 `sm_cvar sv_hibernate_when_empty 0`，`plugin_manager.smx`（`1.2.4`）与 `extend/l4d_player_count_unload_mode.smx`（`1.1.4`）在启动、切图及分帧卸载前同步保持 `sv_hibernate_when_empty = 0`，并在 `SteamWorks_SteamServersConnected` 就绪时立即补写冷启动首次 `l4d_server_status` 心跳，消除空服休眠冻结定时器导致 9 分钟后掉出网页在线服务器总数的现象。

### 2026年12月26日 降低地图统计与枪械配置快照的数据库写入量

- `l4d_stats.smx`（`1.5.8`）将 `maps` 表的地图计数改为先在内存按列累加，每 60 秒以及换图、插件卸载、修改表前缀、清空统计前合并成一条 `UPDATE`，不再逐事件更新整行；玩家积分、季度榜与积分流水的写入时机不变。服务器崩溃时最多丢失约 1 分钟的地图计数。
- `extend/l4d2_weapon_balance_stats.smx`（`1.5.3`）对已存在的 `weapon_balance_configs` 快照，`last_seen` 与 `anne_version` 每小时最多刷新一次，避免每次换图都把约 8KB 的整行重复写入 binlog；新配置仍立即入库。

### 2026年12月26日 历史版本默认老 Anne 枪械并开放投票、单人模式支持换版本与恢复看腿插件

- 新增 2026-08 版枪械配置 `cfg/vote/weapon/AnneHappyOld.cfg` 与 `cfg/vote/weapon/AnneHappyPlusOld.cfg`，并更新 `optional/AnneHappy/text.smx`、`extend/vote.smx` 与 `extend/l4d_stats.smx`：`2026-12` 新版本武器菜单开放新 Anne 与 `zonemod` 两套枪械；切换到历史 Anne 版本（`< 2026-12`）时默认自动切换为老 Anne 枪械，并可投票切换老 Anne、新 Anne、`zonemod` 与旧 Anne+（普通药役与多人娱乐模式需 10 特起，普通药役旧 Anne+ 保持过关/无商店 6 折、特感击杀 8 折积分折扣，并在换图重放后保持旧 Anne+ 的 `sgspread_center_pellet 0`）。
- 单人装B（`alone`，`configs/singleplayermode.txt`）与 1vHunter（`hunters`，拆分独立 `configs/hunters.txt`）均接入 `23-1` 至 `26-12` 的 Anne 版本选择菜单，切回最新版时各自返回原模式，并同步纳入 `scripts/check_infected_version_wiring.py` 校验。
- 在 `cfg/cfgogl/{annehappy,coop,mutation4}/shared_plugins.cfg` 恢复加载一代看腿插件 `extend/Survivor_Legs.smx`，移除 `ShouldHideLegs` 中 `35°` 俯角硬截断（保留跳过 AI Bot 的 `SetTransmit` 过滤），消除平视或微低头时的腿部闪隐。
- `optional/AnneHappy/infected_control26-07.smx`：内鬼选类移植 2026-08 版的刷特池检查，普通特感只能登记 `inf_EnableSIoption` 允许的职业，全牛 / 全猎模式下只能登记 Charger / Hunter；修复切到 `26-7月版本` 后，旁观者可在 1vHunter 登记非 Hunter 特感、在单人装B登记 Boomer / Spitter 的问题。同时与 2026-08 版一致移除内鬼 Tank：所有模式的 `26-07` 都不能再登记 Tank，`z_max_player_zombies` 也不再为其预留额外槽位；`inf_traitor_class_mask` 的 bit 64 仅为回滚兼容保留，不再生效。

### 2026年12月26日 标准 Anne 一级武器改按节奏与代价分工

- `cfg/vote/weapon/AnneHappy.cfg`：取代 12 月 22 日条目的一级主武器数值。AnneHappyPlus 配置保持不变。为配合特感连跳改为纯输入后接近变慢，对特感的整体持续输出比 12 月 19 日版低约 16%；Tank 接近速度变化不大，对 Tank 的整体输出比 12 月 19 日版低约 6%。使用该武器配置的 `annehappy`、`witchparty`、`allcharger`、`alone`、`hunters` 模式同步生效。
- 消音冲锋枪（近距爆发最快，跑动散布大、远距衰减重）：`damage` 30 → 27、`reloadduration` 1.98 → 2.00、`range` 1750 → 2000、`gainrange` 330 → 300、`rangemod` 0.835 → 0.82、`minstandspread` 0.82 → 0.80、`minduckspread` 0.56 → 0.55、`maxmovespread` 1.62 → 1.90、`tankdamagemult` 0.835 → 0.96；250 HP 特感 10 枪击杀覆盖到 193u、11 枪覆盖到 396u。
- Uzi（跑打最稳、远距衰减最小，单发最低、换弹放慢）：`damage` 26 → 22、`reloadduration` 1.78 → 2.00、`rangemod` 0.89 → 0.97、`minstandspread` 0.82 → 0.90、`minduckspread` 0.58 → 0.80、`maxmovespread` 1.24 → 0.90、`spreadpershot` 0.14 → 0.10、`tankdamagemult` 0.875 → 0.98；250 HP 特感 12 枪击杀覆盖到 763u，代价是失去 2 枪 Boomer、4 枪 Spitter 断点。
- MP5（伤害中规中矩，站立很准、蹲下更准，跑打最差）：`damage` 31 → 26、`cycletime` 0.073 → 0.075、`reloadduration` 2.70 → 2.50、`range` 2000 → 2200、`gainrange` 480 → 600、`rangemod` 0.915 → 0.94、`minstandspread` 0.50 → 0.45、`minduckspread` 0.30 → 0.10、`maxmovespread` 2.20 → 3.60、`spreadpershot` 0.145 → 0.08、`spreaddecay` 5.5 → 6.0、`tankdamagemult` 0.82 → 0.96；250 HP 特感 10 枪击杀覆盖到 316u、11 枪覆盖到 809u。
- 木喷（贴脸容错高，远距衰减大于铁喷）：保持 20 颗弹丸，`damage` 19 → 18、`scatterpitch` / `scatteryaw` 1.98 → 2.12、`rangemod` 0.55 → 0.56、`reloaddurationmult` 0.74 → 0.82、`tankdamagemult` 0.79 → 0.82；100u 击杀 250 HP 特感需要 16 颗弹丸、275 HP Jockey 需要 18 颗。
- 铁喷（中距离稳定，装填放慢）：保持 20×15，`scatterpitch` / `scatteryaw` 1.72 → 1.74、`rangemod` 0.80 → 0.785、`reloaddurationmult` 0.82 → 1.00、`tankdamagemult` 0.83 → 0.86。

### 2026年12月26日 硬核模式新增开局自选 T1 主武器

- 新增可选插件 `optional/AnneHappy/l4d2_starting_weapon_select.smx`（及五语翻译 `l4d2_starting_weapon_select.phrases.txt`），仅在硬核药役模式 `cfg/cfgogl/annehappy_hardcore/` 启用：支持玩家在离开安全门前通过 `!gun` / `!guns` / `!xq` 自选 5 把 T1 主武器（消音冲锋枪、Uzi、MP5、木喷、铁喷）或选择「不选（自己捡）」。
- 通过 `clientprefs` 持久化玩家偏好，每关或团灭重开后自动为空手存活生还者发放上次选定的武器（不覆盖已手动拾取的武器）；发枪严格遵守硬核队伍上限（冲锋枪上限 3、单喷上限 3，超限时按随机顺序分配并提示换选），换枪前清除旧主武器防止刷实体，离开安全门后锁定发放（仍可预设下局偏好）。

### 2026年12月27日 rygive 持久化管理员「关闭自身友伤」(!noff) 设置

- `extend/rygive.smx`（及六语 `rygive.phrases.txt`）：接入 `anne_db` 共享 MySQL 连接（`databases.cfg` 的 `rpg` 配置，自动建表 `rygive_self_noff_prefs`）并配合 `clientprefs` 私有 Cookie（`rygive_self_noff`）作为本地缓存与回退，按管理员个人保存 `!noff` / `!rygive` 杂项菜单中的关闭自身友伤开关；设置一次后换图、重连、重开、跨服及切回允许模式都会自动恢复，直到管理员手动改回；未设置过的玩家不受影响（#210）。
- 仅对管理员查询/写入 MySQL，支持将旧本地 Cookie 自动回填迁移至 MySQL，并在数据库不可用时无缝回退至 ClientPrefs；恢复与生效期间仍严格校验管理员权限与当前模式，对抗和清道夫模式继续禁用关闭自身友伤，但不会清掉已保存的个人设置。

### 2026年12月27日 4v4 对抗配置固定生还者人数上限

- `cfg/cfgogl/{zonemod,zoneretro,zonehunters,neomod,nextmod,pmelite,acemodrv,eq,apex}/confogl.cfg`：新增 `confogl_addcvar survivor_limit 4`。这些 4v4 配置原先不设置人数上限，会沿用服务器当前值；若该值大于 4，换图开局时会反复补出多余的生还者 Bot，踢掉后仍会再出现（#209）。1v1、2v2、3v3 配置原本已固定，不受影响。
### 2026年12月27日 26-8月保底版本优化与历史版本切换重构

- 26-8月版本恢复动态难度（归档时曾被固定为单一档位），档位表为 `configs/AnneHappy/dynamic_ai_difficulty_26-08.cfg`。极限档相对专家档的增强减半：有数值的取两档中点；Hunter 免蹲起扑和 Spitter 空中吐痰关闭，口水伤害不变，提前倒计时窗口 6 → 7 秒。26-7月版本同样恢复自己的动态难度，数值不变。
- `infected_control26-08.smx`：卡点时不再无限停刷，改为与现版相同的诱敌放波：倒计时到点先刷出特感上限四分之一的 Hunter / Smoker，最多 8 秒后放出其余特感，交战、推进或散开时立即放行。`inf_antibait_lure_enable 0` 时不放诱饵，到点直接刷。同时把被胆汁覆盖的生还者算作破绽，并修正正在传送的特感被误算成已击杀。
- 26-8月版本特感修复：Jockey 骗推冻结后不能再跳、旁人被推向错误方向；Charger 自然冷却被提前清零、身后墙体与伤害区判断方向错误；Smoker 侧跳加速方向错误、断舌后原地罚站；Boomer 扫喷队列残留；Hunter 起扑时未朝向目标，以及视线夹角算反。
- 历史版本切换：`cfg/vote/Anne/*.cfg` 与 `unloadall.cfg` 改由 `scripts/build_anne_ai_archive.py` 从 `scripts/anne_ai_profiles.json` 生成。切换时按版本还原蹲伏 Hunter 静默、高台出生推力、断舌冷却、舌头穿队友、推 Boomer 封吐、Jockey 定时发声和刷特评分，切走时恢复。22-7 至 24-5月版本可再次投票消耗克，22-12 至 24-5月版本可再次投票狡猾克。

### 2026年12月28日 多人角色与女巫追击上游插件同步

- `duoren/l4d2_witch_pursuit_manager.smx` 升级至 `1.1.1`：规范化 `ReplaceWithBot`/`TakeOverBot`/`ChangeTeam` 交接返回值校验、实体句柄序列号校验、按客户端隔离快照及 `OnMapStart`/`OnPluginEnd` 状态清理；安全区追击改由 `L4D_OnGetScriptValueInt`/`L4D2_OnGetScriptValueInt` 覆写并清理多余的 `CDirector::AllowWitchesInCheckpoints` 签名；新增 `m_clientLookatTarget` 头部朝向同步（修复女巫倒地展示阶段仍盯着旧目标的问题），同时兼容本仓库 `actions.ext` 3 参数回调签名。
- `duoren/l4d2_survivor_identity_manager.smx` 升级至 `1.1.1`：同步上游团灭重启 `round_start_pre_entity` 清理、Windows 电击器/救援柜 `DHookAddParam` 崩溃修复、`HandleCommand_JoinTeam` 早期角色注入、Bot 改名合并与 8 角色自定义模型 ConVar，并保留本仓库的 `L4D2_IdentityManager_ReleaseNewChar` 接口、Hunter 残模修复与 Linux `g_bDirectJoinPending` 下一帧清理。
- `cfg/sourcemod/pve_character_select.cfg`：以 `duoren/l4d2_fix_character_mixed.smx`（`1.7.1` 共创版，含跨世代角色查询修正与多生还者共用开场/`!role` 相机支持，内置 `GameData`/`DynamicDetour` 零额外 include 依赖）替换并移除旧版 `duoren/l4d2_cameo_isolation.smx` 与 `duoren/l4d2_survivor_slot_mirror.smx`。

### 2026年12月28日 修复第一人称看腿插件假腿碰撞导致的服务端射线崩溃

- `extend/Survivor_Legs.smx`（`1.5.3`）：移除假腿与 LMC 覆盖实体上错误的 `m_nSolidType = 6`（`SOLID_VPHYSICS`）设置，统一在创建与切换模型后执行引擎 `DisableCollision` 输入、置为 `SOLID_NONE` + `FSOLID_NOT_SOLID` 并清除 `EFL_USE_PARTITION_WHEN_NOT_SOLID`，将纯客户端视觉假腿彻底移出服务端碰撞空间分区，根治子弹与插件 `TraceRay` 扫中假腿进入 `CBaseAnimating::TestHitboxes` / `SlerpBones` 触发的空矩阵 `SIGSEGV` 崩溃；同时加固 `m_ModelName` 长度边界检查。

### 2026年12月29日 将游戏内赞助模块拆分移出公开插件包

- `extend/join.smx`（`1.9.6`）及六语 `join.phrases.txt`：将游戏内赞助命令（`!donate`、`!wc`、`!wanchen`、`!finish`、`!wccancel`、`sm_donate_reload`）、`configs/anne_donate.cfg` 及相关词条从公开仓库拆分移出，改由独立的私有插件包维护与自动更新；`cfg/sharedplugins.cfg` 增加可选私有加载项 `extend/anne_sponsor.smx`（无该私有插件的公开部署自动忽略，不影响进服换队与自动更新基础功能）。

### 2026年12月29日 修复 anne_fixes 电锯燃料耗尽掉落导致的服务器崩溃

- `anne_fixes`（`1.5.1`，含 Linux 二进制及文档更新）：移除 `CChainsaw::Drop` Detour 在原函数返回后再次调用 `UpdateOwnerAndViewmodel()` 清零 `m_pPlayer` 的逻辑，改为仅在 `Drop` 前通过安全的 `m_hOwner` 句柄同步 `m_pPlayer` / `m_pViewModel`。既继续消除未切出电锯跨持有人掉落时的悬垂指针 `SIGSEGV`，又避免 `CChainsaw::ItemPostFrame()` 在电锯耗尽燃料调用 `DropWeapon()` 后读取已被清零的 `m_pPlayer` 执行 `GiveNamedItem("weapon_pistol")` / `SwitchToNextBestWeapon(NULL)` 引发崩溃。

### 2026年12月29日 优化多人生还者多余 Bot 清理与角色优先级

- `optional/AnneHappy/server.smx`（`2026.12.29`）：修复 `KickAnySurvivorBot` 与 `GetSurvivorCount` 未过滤 `IsClientInKickQueue`（一次清理多个多余 Bot 时重复踢同一目标导致踢不干净）及未排除真人闲置关联替身 Bot（`m_humanSpectatorUserID`）的问题；踢除多余空闲 Bot 时改为按“未知/异常角色 → 场上重复角色 → 跨世代角色 → 已死亡状态 → 补位顺位逆序”挑选目标，在不覆盖真人已选角色、不重刷全队武器的前提下优先保留本图原世代不重复角色。

### 2026年12月29日 修复过渡占位 Bot 归属冲突并停用冗余过渡清理插件

- `cfg/generalfixes.cfg`（并清理 `cfg/cfgogl/annehappy/shared_plugins.cfg` 对应卸载项）：停用 `fixes/l4d2_transition_info_fix.smx`——该插件与已启用的 `fixes/l4d2_fix_changelevel.smx` 功能重叠，且仅靠 `InfoChangelevel::ChangeLevelNow` 与 `info_gamemode` 判定，易在换图/过渡阶段误调 `CDirector::OnServerShutdown` 清空过渡玩家信息并卡住占位 Bot。
- `extend/join.smx`（含 `join_character_select.inc`）：当 `duoren/l4d2_survivor_identity_manager.smx` 运行时，`RestoreSurvivorSwapIdentity` 自动让权不再在 `TakeOverBot`/`GoAwayFromKeyboard` 出生之后强写 `SetEntityModel`（防止破坏动画状态）；`MoveClientToSpectator` 仅在实际离开生还者阵营时清理替身 Bot 的 `m_humanSpectatorUserID`，`Timer_ReleaseSurvivorBotOwnership` 补齐仍在旁观的校验，避免误清过渡占位 Bot 归属；`!join` 无指定观战目标时优先接管玩家自身已绑定的闲置/过渡占位 Bot。
- `duoren/l4d2_survivor_identity_manager.smx` 与 `duoren/l4d2_restart_equipment_manager.smx`：移除对生还者异常 `models/infected/` 或空模型的静默改模掩盖，改为输出 `LogError` 诊断日志，便于直接暴露外部插件造成的模型污染问题。

### 2026年12月29日 修复 Jockey 躲开推击后再骑人

- `optional/AnneHappy/ai_jockey_2.smx`（`2026.12.29`）：生还者出手推击时，Jockey 立即反扑，不再等 0.2 秒推击结束后才起跳。12 月 12 日加入的等待会让 Jockey 避开这次推击，再趁推击冷却骑上生还者，玩家感觉像推击有延迟。推中任何特感后仍不触发反扑，骗推概率、被推冷却和推击延迟宽容不变。

### 2026年12月29日 历史版本切换还原刷点拓展、选靶、刷新频率与模式专属参数

- 26-8月版本刷点：关闭 12 月新增的原生落点检测，并恢复当时的候选点范围。`anne_spawn_accel` 升至 `1.7.3`，新增 `anne_spawn_accel_nav_attr_filter`（默认 `1`，26-8月版本为 `0`），控制是否从候选点剔除蹲伏、跳跃、Tank 专用和小僵尸专用区域。更换拓展后需要重启服务器。
- 选靶：历史版本改用当时的规则文件 `data/l4d_target_override_<版本>.cfg`，并关闭路网距离选靶。`l4d_target_override.smx`（`3.4`）新增 `l4d_target_override_config`；旧版 Tank 重新按规则选人。
- 特感刷新频率：25-11 和 26-7月版本恢复当时各特感的频率；更早版本关闭分特感频率，统一为 0.024。
- 模式专属参数：23-1 至 25-11月版本在单人、1vHunter、全牛和女巫派对中恢复该模式当时的 Charger、Jockey、Hunter 参数；单人模式的 Tank 恢复为不连跳。
- 老枪械没有 MP5 数据：普通药役、女巫派对和全牛使用老 Anne 或旧 Anne+ 枪械时，地图上的 MP5 恢复为消音冲锋枪。

### 2026年12月29日 修复飞扑特感推击滞后补偿压缩扫中窗口与空中接触推开 Jockey 无硬直问题

- `anne_fixes`（`1.5.2`）：新增 `anne_fixes_shove_air_nolagcomp`（默认 `1`），在 `CTerrorWeapon::DoSwing()` 推击扫掠期间对空中/踩在玩家头顶的 Jockey 与飞扑态 Hunter（`m_isAttemptingToPounce != 0`）跳过滞后补偿倒回、改按服务端实时位置判定，避免 `RTT + lerp` 压缩迎面高速飞扑的扫中时间窗，同时保留地面/横向特感推击与枪械射击的滞后补偿。更换扩展后需要重启服务器。
- `fixes/l4d_fix_shove_duration.smx`（`1.5.0`）、`cfg/cfgogl/annehappy/shared_plugins.cfg` 与 `addons/sourcemod/configs/confogl_untracked_cvar_resets.txt`：新增 `l4d_shove_duration_air_jockey_fix`（默认 `0` 不影响对抗/ZoneMod，Anne 模式设为 `1` 仅作用于 AI Jockey 并纳入切模式自动复位），当空中 Jockey 在 `OnLeptOnSurvivor` 接触瞬间因 `IsShoving()` 被推开且原版跳过硬直时，清除 `m_isLeaping`、补齐硬直、清空飞扑惯性并施加反向击退速度与 `Weapon.HitInfected` 命中音效，消除“推中却无声无硬直并继续砸头”的手感问题；同时配合飞扑扫中窗口恢复，将 Anne 模式的 AI Bot 接触宽容收敛为纯延迟补偿（`l4d_shove_duration_bot_base_grace 0.0`、`l4d_shove_duration_bot_max_grace 0.15`），避免收手后空气弹飞或吞掉正常空推反扑。
- `optional/AnneHappy/ai_jockey_2.smx`（`2026.12.29.1`）：恢复 `0.20s` 挥推结算后再判定空推反扑（`SHOVE_REACTION_TIME`），避免生还者刚抬手按右键时 Jockey 立刻中断骗推迎面跳进正在扫掠的推击或宽容窗里白给；推中任何特感仍会清零空推标记取消反扑。

### 2026年12月29日 动态特感难度收敛为「普通 / 困难 / 专家 + 音理」四档并拉满专家纯输入连跳

- `optional/AnneHappy/annehappy_dynamic_ai_difficulty.smx`（`2026.12.27.1`）：自动定档由五档收敛为「普通（`2`）/ 困难（`3`）/ 专家（`4`）」三档，手动固定档保留「音理（`6`）」，取消「简单（`1`）」与「极限（`5`）」。自动阈值直接读取每日分位表的 `ppm_p60`（进入困难，默认 `30.89`）与 `ppm_p90`（进入专家，默认 `63.70`）；底层编号保持不变以兼容 `l4d_stats` 历史地图记录、单人难度加成与发车预设，外部传入旧 `1` / `5` 时自动就近归并至普通（`2`）/ 专家（`4`），回合初未定档保底同步改为普通（`2`）。
- `addons/sourcemod/configs/AnneHappy/dynamic_ai_difficulty.cfg`、`ai_path_movement.inc` 与 `optional/AnneHappy/infected_control.smx`：新专家档（`level4`）保留纯正对抗机制边界（不开 `0s` 瞬拉、`3s` 断舌冷却、空喷增伤或 Hunter 变向蹲扑弹墙，超模机制仅留在音理 `level6`），同时拉高纯 PC 键鼠连跳效率与机动上限（`AirGainScale` 在普通 / 困难 / 专家 / 音理依次为 `0.48 / 0.72 / 0.95 / 1.00`，`YawRate` 为 `380 / 620 / 1020 / 1140°/s`，专家首跳比例 `0.98`、Charger 上限 `500`、全六职业 4.8s 达到纯输入理论极速的 `97.2%–98.4%`）；刷特早检时间 `inf_ai_wave_check_time` 同步对齐为普通 `14.0s` / 困难 `10.0s` / 专家 `8.0s` / 音理 `6.0s`，并重编译全部受影响特感与刷特插件。
- `addons/sourcemod/configs/{annehappy,annehappy_hardcore,annehappy_shotgun,multiplayermode,singleplayermode,hunters}.txt` 与 `docs/plugin_commands.md`：「固定特感难度」投票菜单移除固定简单与固定极限，精简为「自动 / 固定普通 / 固定困难 / 固定专家 / 固定音理」五项。

### 2026年12月29日 同步 SirPlease/L4D2-Competitive-Rework 上游更新至 `187b0e5f2`

- 合入 `upstream/master` 自 `85139a242` 之后的 10 个提交（至 `187b0e5f2`）：
  - Stripper 地图修复：同步 `l4d2_ff04_plant` 事件按钮 3 秒后删门防卡死至 `zonemod` 与 `zonemod_anne`；同步 `l4d_dbd2dc_anna_is_gone` 直升机及相邻树篱阻挡至 `zonemod`，并将仅阻挡生还者（`BlockType = 1`）的 `env_physics_blocker` 同步至 `zonemod_anne`（无配套 Anne Nav 的 `script_nav_blocker` 不复制）。
  - 清理竞技对抗模式配置中已废弃的 `confogl_boss_unprohibit`、`confogl_ghost_warp`、`confogl_ghost_warp_reload` 与 `hc_bridge_car_damage`。
  - 新增 `fixes/l4d2_takeover_state_fix.smx`（在 `cfg/generalfixes.cfg` 加载，并增加空闲帧零开销活跃计数与切图清理）：在真人与生还者 Bot 互相接管时继承无敌帧、硬直、起身动画与推击疲劳，防止切旁观重置状态；真人 Charger 冲锋中途离队或断线时不再秒杀替换 Bot（由 Bot 直线冲完并允许原玩家回特感队接回）；同步退役并归档被取代的 `optional/blockheatseekingchargers.smx`。
  - 新增 `fixes/l4d2_si_sound_fixes.smx`（在 `cfg/generalfixes.cfg` 加载）：修复特感硬着陆播放 `common/null.wav` 掐断并延迟语音 1 秒的问题，使 Smoker/Boomer/Spitter/Charger 受击语音结束后立即恢复待机声，并向 `1500` 单位内的真人生还者补发突破引擎 PAS 盲区的特感语音；各竞技对抗配置同步停载 `optional/l4d2_unsilent_jockey.smx`（保留二进制与源码供 Anne 历史归档版本切换使用）。
  - 新增 `optional/l4d2_ragdoll_tweaks.smx` 并在 `zonemod`、`zonehunters`、`zoneretro` 中替换 `optional/l4d_common_ragdolls_be_gone.smx`（保留后者供 Anne 与战役模式继续清理普感布娃娃并维持电击器尸体可用）。
  - `fixes/command_buffer.smx` 升级至 `2.11.1`（修复同行多命令溢出时后续命令重复执行、超 `511` 字符命令无限重试并缩减单条缓冲内存，同步更新 `command_buffer.games.txt`）。
  - 恢复并重写 `fixes/l4d2_fix_deathspit.smx`（`2.0.1`，在 `cfg/generalfixes.cfg` 加载）以精准修正 `(0, 0)` 偏移导致的隐形酸液/火点；`fixes/l4d2_spit_spread_patch.smx` 升级至 `1.23`（新增 `l4d2_deathspit_max_flames`，竞技对抗配置设为 `1`，保留 `anne_fixes` M1 让权与非公开 ConVar 策略）。
  - `optional/playermanagement.smx` 升级至 `7.2`：修复真人 Boomer 断线炸喷周围生还者、改用 `left4dhooks` 接管生还者 Bot 与读取排队捶地状态、单帧重旁观与颜色标签回复，同时保留本仓库换队 `b` 权限位与 Anne 模式 Tank 交还 Bot 切旁观定制。

### 2026年12月29日 修复历史版本切换的 `anne_nextbot` 26-07 回调断代、空中技能限制泄漏、MP5 即时替换与子模式切回菜单

- `anne_nextbot`（`1.4.2`）与 `scripts/check_anne_ai_archive.py`：恢复 `26-07` 归档 Tank 与 Charger AI 依赖的双参数路径回调 `AnneNextBot_OnTankPathFollowerUpdate` 与 `AICharger3_OnPathFollowerUpdate`（无新版快照监听者时跳过冗余快照构建，并在 `sm_anne_nextbot_status` 合并统计监听数），修复切换到 `26-07` 时 Tank 与 Charger 路径前瞻、连跳转向及卡死路径失效回调 0 次触发的问题；归档校验脚本同步增加扩展 Forward 签名与注册连续性检查。更换扩展后需要重启服务器。
- `optional/AnneHappy/l4d_air_abilities_patch.smx`：监听 `AnnePluginVersion` 与 `l4d_air_abilities_patch_neri` 按时代独立管理各内存补丁与空中激活门控——`22-06 ~ 26-08` 恢复全难度（含 `26-07`/`26-08` 音理档）Charger 常驻空中起冲且不再受 12 月新增的 `ai_charger3_air_charge` 拦截，`22-06 ~ 22-12` 恢复默认开启 Boomer 空中喷吐，`26-12` 现版保持仅音理档按各自开关启用。
- `optional/AnneHappy/text.smx`：在普通药役、女巫派对和全牛切换到历史老 Anne / 旧 Anne+ 枪械时，除同步 `l4d2_addweaponrule` 与 `l4d2_spawn_variety_mp5_keep 0` 外，立即并在回合开局兜底将地图已刷出的 MP5 刷新点、散落单枪及生还者已持有的 `weapon_smg_mp5` 替换为消音冲锋枪，避免本局残留退化为官服原版白板 MP5。
- 子模式版本菜单与早期模式参数：将共用的 `configs/multiplayermode.txt` 拆分为 `configs/witchparty.txt`（`sm_fchmatch witchparty`）与 `configs/allcharger.txt`（`sm_fchmatch allcharger`）并在 `check_infected_version_wiring.py` 增加各模式 `votecfgfile` 切回自身模式的门禁校验，修复女巫派对与全牛从历史版本投回最新版时误跳到普通药役的问题；同时为 `22-06 ~ 22-12` 补齐单人模式 `ai_Tank_Bhop 0`（含 `22-12` 单人/全牛历史 AI 参数），防止手动切入早期档位时强开单人 Tank 连跳。

### 2026年12月29日 新增 26-08 专属枪械配置并开放全版本六套武器投票

- 新增 `cfg/vote/weapon/AnneHappy2608.cfg`（`ZonemodWeapon 4`）与 `cfg/vote/weapon/AnneHappyPlus2608.cfg`（`ZonemodWeapon 5`），专供 `26-08` 版本默认及全版本投票选用：两套配置在 `2026-08` 对应版本基线上整体温和提升约 `3%–5%`（主要通过降低远处衰减、略收跑打扩散与缩短 MP5 换弹实现，副/特殊武器保持不变），并将 Uzi 与 MP5 对齐至同档消音冲锋枪强度——消音冲锋枪维持原伤害并收紧远处衰减与跑打（`rangemod 0.88`、`maxmovespread 1.60`、`spreadpershot 0.22`，`26-08 Anne+` `tankdamagemult 0.90`），Uzi 定位低伤跑打激光（`26-08` 为 `20` 伤 / `0.945` 衰减 / `0.85` 移散 / `0.11` 每发 / `1.85s` 换弹 / `1.10` 打克，`26-08 Anne+` 为 `21` 伤 / `0.96` 衰减 / `0.82` 移散 / `0.10` 每发 / `1.75s` 换弹 / `1.02` 打克），MP5 定位跑打弱、站蹲极准的 60 发架点枪（`26-08` 为 `26` 伤 / `0.905` 衰减 / `580u` `gainrange` / `2.45s` 换弹 / `0.40/0.10/3.60` 散布 / `0.08` 每发 / `1.02` 打克，`26-08 Anne+` 为 `28` 伤 / `0.915` 衰减 / `580u` `gainrange` / `2.40s` 换弹 / `0.93` 打克），双喷保持原弹丸与装填、仅放宽远处衰减（`26-08` 木/铁喷 `rangemod 0.80 / 0.82`，`26-08 Anne+` 木/铁喷 `0.82 / 0.83`）。
- 更新 `include/anne_ai_version.inc`、`optional/AnneHappy/text.smx`、`extend/vote.smx`、`extend/l4d_stats.smx`、六语 `text.phrases.txt` 及 `addons/sourcemod/configs/{annehappy,witchparty,allcharger,singleplayermode,hunters}.txt`：
  - 按版本自动匹配默认武器：`26-08` 及更早的历史版本统一默认 `AnneHappy2608`（`4`），`26-12` 及正式版默认 `AnneHappy`（`0`），历史版本仍可随时投票切回原版老枪 `AnneHappyOld`（`3`）与 `AnneHappyPlusOld`（`2`）。
  - 所有 Anne 版本均开放投票切换全部 6 套枪械（`zonemod`、`AnneHappyOld`、`AnneHappyPlusOld`、`AnneHappy2608`、`AnneHappyPlus2608`、`AnneHappy` 正式版）；`AnneHappyPlusOld` 与 `AnneHappyPlus2608` 在非单人模式下仍须 10 特以上并保持 `sgspread_center_pellet 0` 与普通药役过关/无商店 6 折、特感击杀 8 折积分折扣；仅在选用无 MP5 数据的 7 月前老枪（`2` / `3`）时将地图 MP5 替换为消音冲锋枪，`26-08` 枪械与正式版均保留地图 MP5 正常刷新。

### 2026年12月29日 恢复 26-07 / 26-08 归档版本六档动态难度并补齐跨版本投票复位

- `optional/AnneHappy/annehappy_dynamic_ai_difficulty.smx`（`2026.12.29.1`）、`extend/vote.smx` 与 `addons/sourcemod/configs/{annehappy,witchparty,allcharger,singleplayermode,hunters,annehappy_hardcore,annehappy_shotgun}.txt`：在 `26-12` 现版保持四档动态难度（普通 `2` / 困难 `3` / 专家 `4` + 音理 `6`，隐藏 `sm_aidiff 1` 与 `sm_aidiff 5` 投票）的同时，按 `AnnePluginVersion` 为 `26-07` 与 `26-08` 归档版本恢复当时的完整六档动态难度（自动档 `1..5` + 音理 `6`、数据库四分位阈值 `p60/p75/p90/p95` 与简单/极限固定档投票），消除切到 `26-07` / `26-08` 后 `level1` 与 `level5` 无法触发及自动定档错位上移一档的问题。
- `scripts/anne_ai_profiles.json` 与 `ai_versions/{22-07,22-11,26-07,26-08}`：为 `26-07` 与 `26-08` 补齐切入时一次性复位 `ah_ai_dynamic_fixed_level 0` 与 `ah_ai_dynamic_tank_bhop_override`（普通模式 `-1`，`alone` 单人模式 `0`），防止跨版本切换时残留上一版本的固定难度或 Tank 连跳投票覆盖；同时为 `22-07` 与 `22-11` 补齐 `alone` 与 `allcharger` 子模式当时的 Charger / Jockey 参数。
- `plugin_manager.smx`（`1.2.5`）与 `scripts/check_cfgogl_cvar_hygiene.py`：新增 `pm_match_post_execcfg`（默认 `sourcemod/player_weapon_attrs_autoload.cfg`），在模式分阶段插件加载队尾自动补载本机已部署的私有自动加载配置（过滤中间 `load_lock` 交由 Confogl 统一收尾），修复通过 `sm_fchmatch` 切换子模式或从历史版本投回最新版后第一张图丢失私有武器属性与赞助授权插件的问题。

### 2026年12月29日 推进至 2027-01 正式版

- 将全部 Anne 模式（`annehappy`、`annehappy_hardcore`、`annehappy_shotgun`、`witchparty`、`allcharger`、`alone`、`hunters`）的 `AnnePluginVersion` 推进至 `2027-01`，`optional/AnneHappy/infected_control.smx` 升级至 `2027-01-01.1`（`BUCKET_CACHE_VER` 同步为 `2027-01`），7 份版本投票菜单的最新版本标签同步更新为 `27-1月最新版本`（及各子模式对应前缀）。`2026-12测试版` 直接替换，不保留回滚投票归档（历史可切换版本维持 `26-08` 及更早版本）。
- 同步将 `include/anne_ai_version.inc` 的历史归档版本上界更新至 `< 202701`，并重编 `text.smx`、`vote.smx`、`annehappy_dynamic_ai_difficulty.smx`、`spawn_vote_menu.smx`、`l4d_air_abilities_patch.smx` 与 `l4d_stats.smx`。

### 2026年12月30日 修复 NextBot 空中连跳模型甩头同步并下调专家档连跳参数至 0.90

- `optional/AnneHappy/ai_path_movement.inc`、`addons/sourcemod/configs/AnneHappy/dynamic_ai_difficulty.cfg` 与 7 个特感连跳插件（`ai_boomer_3.smx`、`ai_charger3.smx`、`ai_jockey_2.smx`、`ai_smoker3.smx`、`ai_spitter_3.smx`、`ai_tank3.smx`、`si_push_when_spawn.smx`）：
  - 修复 AI 特感纯按键连跳时客户端模型不随 A/D 侧移左右甩头的问题：`NextBotPlayer` 每帧在 `OnPlayerRunCmd` 前调用 `PlayerBody::Upkeep()->SnapEyeAngles()` 将 `pl.fixangle` 置为 `FIXANGLE_ABSOLUTE`，导致 `CPlayerMove::RunCommand` 跳过 `pl.v_angle = ucmd->viewangles`，仅触发底层 `AirMove` 加速而 `m_angEyeAngles` 与 `m_PlayerAnimState` 始终直视目标；现于 `AIPathMovement_AirInput` 同步写入 `Prop_Data` `"v_angle"`，使服务端朝向、广播视角与骨骼动画真实跟随空中侧移甩头（不调用 `TeleportEntity` 干扰物理或 IK）。
  - 将专家档（`level4` 及兼容镜像 `level5`）的纯输入连跳空中加速效率 `AIPathMovement_GetAirGainScale`（由 `0.95`）、同步系数 `sync`（由 `0.95` / `0.96`）与 Spitter / Charger / Boomer / Tank 首跳比例 `first_hop_ratio`（由 `0.98`）统一下调至 `0.90`，并更新 `scripts/check_si_bhop_purity.py` 与 `scripts/check_tank_turning.py` 回归校验。

### 2026年12月30日 修复伤害显示插件多项结算与渲染问题并调整私有武器属性补载顺序

- `extend/l4d2_damage_show.smx`（`2.6`）：
  - 以按受击目标记录的 `SDKHook_OnTakeDamage` 受伤前生命/倒地快照（`g_iPreDamageHealth`、`g_bPreDamageIncap`）替代原先按攻击者分槽缓存的 `g_iVitcimHealth` 与 `remain > 1` 阈值，修复多人集火击杀回退为 `m_iMaxHealth` 或旧血量、剩余 `1` 血误判致死、爬梯 Tank `1` 血锁血虚标以及地面 Tank 致死进入 `IncapacitateHulk` 跳过 `player_hurt` 导致最后一击丢数或鞭尸余弹继续跳字的问题。
  - 过滤 `0` 伤害回调（无敌帧、被拦截友伤不再跳 `0` 或刷新累加窗口），保留多弹丸霰弹枪合并与 `0.10s` `g_Sum` 累加窗口内的 `DMG_HEADSHOT` 爆头染色，新增 `round_start` / `player_spawn` 槽位缓冲清理防止复用特感 Bot 串数，将 3D 世界跳字升级为四角广告牌顶点（`DigitQuad`）消除高低仰俯角拉伸倒置，并补齐数据库不可用时的异步 Cookie 晚到回退、断连句柄释放、关闭菜单/退服静默落库与卸载刷写。
- `plugin_manager.smx`（`1.2.6`）与 `scripts/check_cfgogl_cvar_hygiene.py`：调整 `QueueOptionalMatchPostConfigs()` 在 `g_aStagedCmds` 中的插入位置，使 `pm_match_post_execcfg`（`sourcemod/player_weapon_attrs_autoload.cfg`）在 `generalfixes.cfg`（`anne_db`、`left4dhooks`）之后、任何武器预设与统计指令（`l4d2_player_attr_db_weapon_config`、`ZonemodWeapon`、`sm_weapon_attributes_reset`、`sm_weapon`、`extend/l4d_stats`、`extend/l4d2_weapon_balance_stats`）之前执行，修复从默认战役直切 `annehappy_hardcore` 等模式时武器预设先于私有武器属性插件执行导致首图 `l4d2_player_attr_db_weapon_config` 未命中对应档位的问题。

### 2026年12月31日 修复特感空中甩头后看丢侧面目标与音理档 Smoker 空中吐舌放空

- `optional/AnneHappy/ai_path_movement.inc` 与 `ai_tank3.smx`、`ai_charger3.smx`、`ai_jockey_2.smx`、`ai_smoker3.smx`、`ai_boomer_3.smx`、`ai_spitter_3.smx`：
  - 12 月 30 日起空中侧移会真实转动特感视角，目标绕到飞行方向侧面时，带视野角度的可见判定会误报看不见。现在侧移期间及其后 `0.8` 秒内只检查遮挡，其余时候仍按原视野角度判定，隔墙目标依旧不可见。
  - Tank 与 Charger 不再因此停止空中直追、反向刹车或冲锋前对线；Jockey 不再因 `m_hasVisibleThreats` 约 `0.5` 秒才刷新一次而丢失连跳和空中转向；Boomer 落地喷吐与 Spitter 落地补吐不再被推迟或丢掉。
  - 音理档 Smoker 空中吐舌时，在按下攻击的同一帧先对准目标，避免偏出对抗模式约 `10°` 的吐舌范围后空吐并进入冷却。其他难度仍禁止空中吐舌。
- 新增 `scripts/check_si_hop_sight.py`，覆盖目标在侧面、背后、隔墙及视角恢复后的可见判定和空中吐舌瞄准。

### 2026年12月30日 同步上游生还者身份管理 v1.1.4 与角色索引池管理 v1.0.2

- `duoren/l4d2_survivor_identity_manager.smx`（`1.1.4`）：同步上游 `HandleCommand_JoinTeam` Post 收尾与交接作用域优先级修复，防止战役模式下 `jointeam 3` 被拒绝回切后同一帧内执行 `!join`（`TakeOverBot`）时把旧死亡生还者身份泄漏到新接管 Bot 身上，并统一 Linux / Windows 直接加入生还者失败或回退时的 `g_bDirectJoinPending` 清理；继续保留本地 `L4D2_IdentityManager_ReleaseNewChar` 接口与异常模型诊断日志。
- `duoren/l4d2_survivor_set_manager.smx`（`1.0.2`）：同步上游按需惰性读取与缓存 `survivor_set` 机制（`GetMissionSetCached` / `GetEffectiveSetCached`），避免在 `OnPluginStart` 地图未就绪阶段提前调用 `CTerrorGameRules::GetMissionInfo`，同时维持进图后 `FastGetSurvivorSet` 零 SDKCall 热路径。

### 2026年12月30日 微调现行版 MP5 散布、消音冲锋枪衰减与三把冲锋枪对克倍率

- `cfg/vote/weapon/AnneHappy.cfg`：
  - MP5：收拢站蹲激光精度与极端跑打惩罚的两极差距——`minstandspread` `0.45 → 0.55`、`minduckspread` `0.10 → 0.20`、`spreadpershot` `0.08 → 0.10`、`maxmovespread` `3.60 → 2.70`，在保持 MP5 为 T1 定点最稳、移动最差定位的前提下改善边走边打与拉扯手感。
  - 消音冲锋枪：恢复原生二次衰减区间并平滑中远衰减——`range` `2000 → 2200`、`gainrange` `300 → 900`、`rangemod` `0.82 → 0.75`，保留近距离爆发第一定位并在 `500u` 起自然让位给 Uzi / MP5，同时消除 `1100u` 以外因二次衰减过早触发导致的极端刮痧。
  - 三把冲锋枪对克倍率对齐 `26-08` 打克输出水平：消音 `tankdamagemult` `0.96 → 1.04`、Uzi `0.98 → 1.01`、MP5 `0.96 → 1.00`。

### 2026年12月31日 修复历史版本切换命令缓冲溢出及跨版本投票/统计边界问题

- `optional/AnneHappy/text.smx`、`cfg/vote/Anne/Anne*.cfg` 与 `cfg/vote/Anne/apply/Anne*.cfg`：新增 `anne_unload_ai <applyCfg>` 分帧切换命令，首帧按 `cfg/vote/Anne/unloadall.cfg` 顺序解锁并仅卸载当前实际已加载的 AI / 刷特 / `settings.smx` 插件，次帧缓冲区清空后再加载目标版本配置，彻底避免 `unloadall.cfg`（9.7 KB）超过 L4D2 引擎 8,192 字节 `CCommandBuffer` 上限引发的延迟反手卸载与解锁顺序倒置；同时修正 `!xx` 仅在支持该特性的归档版本（`22-07`–`24-05` 消耗克、`22-12`–`24-05` 狡猾克）读取对应 ConVar，杜绝现行版误读残留 `ai_TankConsume`。
- `include/anne_ai_version.inc`、`extend/vote.smx` 与 `cfg/cfgogl/witchparty/shared_settings.cfg`：将 `AnneAI_IsArchivedVersion()` 下限修正为覆盖 `21-7-7`–`2022-02` 兼容版，把 `exec vote/tank_bhop_on.cfg` / `tank_bhop_off.cfg` 纳入 AI 投票门控（`22-06` 起可用，兼容版禁用，且投票期间切版本自动作废），在 `2027-01` 现行版（`ai_tank3.smx`）隐藏并拦截已退役的旧 `ai_tank_2` 专属消耗克与狡猾克投票（`vote/Consume_on.cfg`、`Consume_off.cfg`、`ai_TankSneakTime`），并移除 `witchparty` 中多余的 `confogl_addcvar ai_Tank_Bhop 1` 防止换图覆盖投票结果。
- `extend/l4d_stats.smx` 与 `extend/rpg.smx`：修复切到 `25-11` 及更早无动态难度版本后，因残留 `ah_ai_dynamic_current_level` / `ah_ai_dynamic_fixed_level` 导致 `Alone` 单人难度加分失效及地图通关计时记录错误档位的问题；限制 `GetAnneVersion()` 仅在 7 个 Anne 系列模式生效时采集 `AnnePluginVersion`（退出至普通战役或非 Anne 模式时统一回退 `"NonAnne"`，避免写入残留默认值 `"Latest"`），并补齐 `WitchParty` / `AllCharger` / `Alone` / `1vHunters` 在 V2 地图速通记录中的 `AnnePluginVersion` 分桶；同时让 `rpg.smx` 兼容 `22-10` 及更早未注册 `infected_control` 库的归档刷特插件。

### 2027年1月1日 删除武器配置注释和更新日志里的强度限制

- `cfg/vote/weapon/AnneHappy.cfg` 与 `cfg/vote/weapon/AnneHappyPlus.cfg`：删除注释里限制枪械强度的说法。四语更新日志里 2026 年 11 月和 12 月的同类说法也一并删除，当时的数值改动记录保留。枪械数值不变。

### 2027年1月1日 乘梯运行期间冻结刷特波次时钟并静默清理旧楼层残余特感

- `optional/AnneHappy/infected_control.smx` 与 `optional/AnneHappy/infected_control26-08.smx`（新增独立 `elevator_ride.inc`，联动各自 `wave_decider.inc`、`anti_baiter.inc`、`wave_control.inc` 与 `teleport_monitor.inc`）：
  - **乘梯运行态识别**：通过 `m_hGroundEntity -> m_hMoveParent` 承载链识别 `func_elevator` 以及垂直升降中的 `func_tracktrain` / `func_movelinear` / `func_door`（同时基于载体局部相对坐标保持轿厢内原地起跳判定，不误判大厅外开门防守或水平列车）。
  - **杜绝电梯内攒波与偷跑下一波时钟**：当至少半数存活生还者位于移动中的电梯内时，立即清空尚未刷出的待刷队列与传送/原地复用队列，正交冻结 `WaveDecider` 与 `Anti-Bait` 时钟，并在电梯到站停稳确认（`0.35s`）后按新楼层重建 Anti-Bait 空间/Flow 基线、为临近到点的倒计时保底留出 `4.0s` 出轿厢缓冲，彻底消除“进梯打一波 + 出梯吃攒波 + 偷跑计时紧接第三波”的连刷问题。
  - **旧楼层残余特感静默清理**：乘梯期间暂停传送入队，并对不在活跃电梯内、未控人且已脱离视线或拉开跨层高度差（`>= 220u`）的旧楼层 AI 特感直接静默踢除（不记死亡 CD、不回填传送队列）。

### 2027年1月1日 修复一代图 TAB 计分板左侧隐身与生还者角色 UI/模型错位

- `duoren/l4d2_survivor_set_manager.smx` 与 `cfg/sourcemod/pve_character_select.cfg`：将 `Identity_of_l4d2_in_l4d1_map` 默认值由 `1` 改为 `0`，保持一代图服务端使用原生 `survivor_set = 1`（内部 `m_survivorCharacter` 为 `0..3`），消除服务端强置 `4..7` 而客户端本地 `FastGetSurvivorSet() == 1` 且 `CTerrorClientScoreBoardDialog` 仅扫描 `0..3` 导致的一代角色在 TAB 左侧集体隐身或仅剩 1 人显示的问题。
- `duoren/l4d2_survivor_identity_manager.smx`：
  - `Frame_ApplyIdentityAssignment` 在 `g_iNewChar[client] >= 0` 分支补齐 `m_survivorCharacter` 同步写入，修复未走 `SetCharacter` 路径时只更换 3D 模型不更新 `m_survivorCharacter` 造成的 HUD / TAB 角色头像与模型错配。
  - `Hook_ChangeLevelNow_Post` 与 `OnMapStart` 增加 `CDirector::IsInTransition()` 校验，防止 `AnneHappy` 等 `versus` 底层模式触发 `InfoChangelevel::ChangeLevelNow` 时假阳性置位 `g_bInTransition` 跳过开局角色注入；同时将 `FillRemainingSurvivorTeamSlotsWithBots` 改为 `Hook_Pre` 退出过渡态，使补位新 Bot 正常接受角色分配，并让 `OnMapStart` 预缓存全部 8 个标准生还者模型、`Frame_SyncBotName` 优先按实体当前模型匹配真实角色名。
- `extend/join.smx`（`join_character_select.inc`）：`ApplySurvivorModel` 在更换当前地图原生代生还者模型且目标 `0..3` 槽位空闲（或安全区内仅被跨代模型占用）时同步更新 `m_survivorCharacter` 与 Bot 名称，消除非 PVE 模式下管理员角色喜好或 `!csc` 换模后的 UI 与模型不匹配。

### 2027年1月2日 重整现行版与 26-08 武器阶梯、恢复双喷蹲射零散布并统一武器档位门控

- `include/anne_ai_version.inc`、`extend/vote.smx` 与 `optional/AnneHappy/text.smx`：
  - 新增 `AnneAI_IsWeaponModeAvailable(weaponMode, isSinglePlayer)` 与 `AnneAI_IsSinglePlayerMode()` 统一武器档位门控，并将 `vote.sp` 与 `text.sp` 的单人模式判定统一收敛为优先读取 `LGO_GetConfigName`、回退 `l4d_ready_cfg_name` 同源逻辑：`2027-01` 正式版多人模式仅开放正式 `AnneHappy`（`ZonemodWeapon 0`）与 `zonemod`（`ZonemodWeapon 1`）；单人模式（`Alone` / `1vHunters`，默认 `0`）与 `2026-08` 及更早历史版本（默认 `4`）开放全部 6 套武器（`0..5`）投票与运行赋值（非单人模式下 `2` 与 `5` 仍需 `l4d_infected_limit >= 10`）。
  - `AnneHappyPlus2608.cfg` 开启中心弹丸 `sgspread_center_pellet 1`，`text.smx` 换图次帧同步仅对 7 月前 `AnneHappyPlusOld`（`ZonemodWeapon 2`）维持 `0`，其余档位均为 `1`；同时将全部三套配置（`AnneHappy.cfg`、`AnneHappy2608.cfg`、`AnneHappyPlus2608.cfg`）的木喷与铁喷蹲伏散布 `minduckspread` 统一设为原生 `0.0`，恢复蹲定预瞄时的零随机中心弹道，并补齐所有冲锋枪的 `minairspread` 使其严格高于 `maxmovespread`。
- `cfg/vote/weapon/AnneHappy.cfg`（正式版枪械，强化冲锋枪距离/姿态分工并使副武器回归经典伤害与原生衰减基线）：
  - Uzi（`smg`）：`damage 23`、`range 2500`、`rangemod 0.88`、`gainrange 900`、`tankdamagemult 0.98`、`reloadduration 1.75`、站/蹲/空中/移动散布 `0.75 / 0.50 / 1.15 / 0.88`、`spreadpershot 0.12`、`spreaddecay 6.0`、`maxspread 16.0`（`174u` 内 `7` 枪 `150 HP` 空爆、`13` 枪击杀 `275 HP` Jockey，`356u` 内 `12` 枪击杀 `250 HP` 特感）。
  - 消音冲锋枪（`smg_silenced`）：`damage 27`、`range 2200`、`rangemod 0.78`、`gainrange 900`、`tankdamagemult 0.97`、`reloadduration 1.95`、站/蹲/空中/移动散布 `0.82 / 0.55 / 1.90 / 1.75`、`spreadpershot 0.16`、`spreaddecay 5.5`、`maxspread 22.0`（`155u` 内 `2` 枪清 `50 HP` 普感/Boomer、`10` 枪击杀 `250 HP` 特感，`323u` 内 `11` 枪击杀 `250 HP` 特感，于 `~330u` 干净交棒给 MP5）。
  - MP5（`smg_mp5`）：`damage 26`、`cycletime 0.075`、`range 2300`、`rangemod 0.925`、`gainrange 640`、`clipsize / defclip 60`、`reloadduration 2.45`、`tankdamagemult 1.00`、站/蹲/空中/移动散布 `0.40 / 0.12 / 2.65 / 2.50`、`spreadpershot 0.08`、`spreaddecay 6.0`、`maxspread 25.0`（`252u` 内 `2` 枪清普感、`10` 枪击杀 `250 HP` 特感，`754u` 内 `11` 枪击杀 `250 HP` 特感）。
  - 双喷与副武器：木喷设为 `16×20`、`scatterpitch / scatteryaw 2.28`、`minduckspread 0.0`、`rangemod 0.66`、`reloaddurationmult 0.82`、`tankdamagemult 0.87`（`161u` 内全中秒 `275 HP` Jockey、`250u` 内全中秒 `250 HP` 特感）；铁喷设为 `17×17`（`1+8+8` 对称双环）、`scatterpitch / scatteryaw 1.73`、`minduckspread 0.0`、`rangemod 0.78`、`reloaddurationmult 0.88`、`tankdamagemult 0.88`（`252u` 内全中秒 `250 HP` 特感）；马格南设为 `damage 100`、`rangemod 0.75`、站/蹲/空中/移动散布 `1.15 / 0.48 / 2.50 / 1.95`、`spreadpershot 1.50`、`maxspread 18.0`、`tankdamagemult 0.80`（原生 `2` 层穿透，`1204u` 内 `2` 枪破石与 `1` 枪秒 `50 HP` 普感/Boomer，`500u` 内 `2` 枪空爆，`303u` 内 `3` 枪救急秒 `250 HP` 特感、`144u` 内 `3` 枪秒 `275 HP` Jockey）；小手枪/双枪设为 `damage 45`、`rangemod 0.75`、站/蹲/空中/移动散布 `1.25 / 0.70 / 2.50 / 1.95`、`spreadpershot 0.76`、`spreaddecay 5.2`、`maxspread 6.8`、`tankdamagemult 0.78`（`119u` 内 `6` 枪秒 `250 HP` 特感、`387u` 内 `7` 枪，`293u` 内 `4` 枪空爆，`521u` 内 `3` 枪破石，`1021u` 内 `2` 枪清普感）。
- `cfg/vote/weapon/AnneHappy2608.cfg`、`cfg/vote/weapon/AnneHappyPlus2608.cfg`、`cfg/vote/weapon/AnneHappyOld.cfg` 与 `cfg/vote/weapon/AnneHappyPlusOld.cfg`：
  - `AnneHappy2608.cfg`：还原 8 月 `24` 伤 Uzi（`rangemod 0.85`、`gainrange 0`、`reloadduration 1.80`、站/蹲/空中/移动散布 `0.78 / 0.52 / 1.15 / 0.86`、`spreadpershot 0.11`、`maxspread 18.0`、`tankdamagemult 0.97`）、`25` 伤消音冲锋枪（`rangemod 0.84`、`gainrange 900`、`reloadduration 2.00`、站/蹲/空中/移动散布 `0.88 / 0.60 / 1.85 / 1.65`、`spreadpershot 0.22`、`spreaddecay 5.0`、`maxspread 30.0`、`tankdamagemult 1.00`）与 `26` 伤 MP5（`range 2200`、`rangemod 0.92`、`gainrange 600`、`reloadduration 2.45`、站/蹲/空中/移动散布 `0.40 / 0.12 / 2.65 / 2.50`、`spreadpershot 0.08`、`maxspread 25.0`、`tankdamagemult 0.99`）；双喷为 `16×17` 铁喷（`1.76°`、`minduckspread 0.0`、`rangemod 0.79`、`reloaddurationmult 0.90`、`tankdamagemult 0.96`，`137u` 内全中秒 `250 HP` 特感并保留对 Jockey 一喷接推节奏）与 `14×20` 木喷（`2.38°`、`minduckspread 0.0`、`rangemod 0.75`、`reloaddurationmult 0.88`、`tankdamagemult 0.98`）；马格南与手枪同正式版 `AnneHappy.cfg`（`100` 伤 / `0.75` 衰减 / `0.80` 打克马格南与 `45` 伤 / `0.75` 衰减 / `0.76` 防炸膛扩散 / `0.78` 打克手枪）。
  - `AnneHappyPlus2608.cfg`：开启 `sgspread_center_pellet 1`；Uzi 设为 `damage 24`、`rangemod 0.92`、`gainrange 900`、`reloadduration 1.70`、站/蹲/空中/移动散布 `0.70 / 0.45 / 1.10 / 0.82`、`spreadpershot 0.10`、`maxspread 16.0`、`tankdamagemult 0.94`；消音冲锋枪设为 `damage 27`、`rangemod 0.86`、`gainrange 900`、`reloadduration 1.92`、站/蹲/空中/移动散布 `0.80 / 0.52 / 1.75 / 1.60`、`spreadpershot 0.16`、`spreaddecay 5.5`、`maxspread 22.0`、`tankdamagemult 0.93`；MP5 设为 `damage 28`、`range 2300`、`rangemod 0.935`、`gainrange 640`、`reloadduration 2.40`、站/蹲/空中/移动散布 `0.36 / 0.12 / 2.50 / 2.35`、`spreadpershot 0.10`、`maxspread 22.0`、`tankdamagemult 0.93`；双喷为 `18×17` 铁喷（`1.68°`、`minduckspread 0.0`、`rangemod 0.81`、`reloaddurationmult 0.80`、`tankdamagemult 0.92`）与 `17×20` 木喷（`2.20°`、`minduckspread 0.0`、`rangemod 0.72`、`reloaddurationmult 0.75`、`tankdamagemult 0.88`）；马格南与手枪同正式版 `AnneHappy.cfg`（`100 / 0.75 / 0.80` 与 `45 / 0.75 / 0.78`）。
  - `AnneHappyOld.cfg` 与 `AnneHappyPlusOld.cfg`：保留 7 月前老枪全部原始基线属性，仅将 `pistol` 的 `spreadpershot` 由 `1.4` 修正为 `0.75`、`maxspread` 由 `20` 修正为 `6.5`，修复双枪连点扩散炸膛至 `19.5°` 的问题。

### 2027年1月2日 优化隐形酸液修复与旁观记忆轮询开销并同步数据库与命令文档

- `fixes/l4d2_fix_deathspit.smx`（`2.0.2`）：在 `InfernoThinkPost` 完成零坐标差火焰修正后，当 `m_fireCount >= L4D2Direct_GetInfernoMaxFlames(entity)`（酸液火焰数已达扩散上限）时立即解绑该实体的 `SDKHook_Think` / `SDKHook_ThinkPost`，省去酸液存续后半程的冗余逐帧回调开销。
- `extend/l4d2_spec_target_memory.smx`（`1.1.1`）：定时轮询前先检查场上是否存在真人旁观者，无真人处于旁观队时跳过 `RefreshIdleOwners()` 闲置归属扫描。
- `extend/anne_team_preset.smx`、`addons/sourcemod/configs/l4d2_private_license.cfg.example`、`database.sql` 与中英文文档（`README.md`、`README.en.md`、`docs/database.md`、`docs/plugin_commands.md`）：将 `sm_team_preset` 的 `ai_diff` 用法说明更新为现行四档加音理档 `0|2|3|4|6`；将私有授权示例更新为 `sourcebans:SID` / `sb_servers` 结构；在 `database.sql` 与数据库文档中补齐 `rygive_self_noff_prefs` 表基线（共 40 张业务表），并同步更新命令索引、6 套武器投票门控说明及 `join_autoupdate 0` 默认配置说明。

### 2027年1月2日 同步 SirPlease/L4D2-Competitive-Rework 上游更新至 `19c5021cc`

- 合入 `upstream/master` 自 `187b0e5f2` 以来的 12 个提交（至 `19c5021cc`）；上游本次没有 Stripper 改动，`zonemod_anne` 无需镜像：
  - `confoglcompmod.smx`（`2.6.2`）：`confogl_match_autoload` 改为等玩家完全连入后再加载模式，减少客户端崩溃；空配置名不再只卸载插件；先确认地图存在再切换配置，上次指定的地图不再被后续加载误用；空服刚启动就加载模式时，首图多余的药和医疗包会正常清理；`gauntlet_finale_start` 类救援关按救援关处理 Tank；名字带颜色标签的玩家也能因非法客户端参数被踢出。未加载模式时 `sm_fchmatch` 等同 `sm_forcematch`。保留本地分帧加载、CVar 快照恢复和大小写兼容的配置名解析。
  - `optional/l4d2_hybrid_scoremod.smx`（`2.3.0`）：合并原 `l4d2_hybrid_scoremod_zone.smx`，由新增的 `sm2_incap_penalty`（默认 `0`）控制倒地惩罚，`zonemod`、`zonehunters`、`zoneretro`、`neomod`、`nextmod` 设为 `1`。奖励分改经除颤器惩罚结算，`!health` 与实际得分一致；修复决胜分判错队伍、霰弹枪友伤不扣伤害分、游戏自动解除挂边和接管倒地 Bot 时误扣伤害分。旧 zone 插件与翻译已移除，源码归档。`optional/spechud.smx`（`3.10.4`）改用新的总分接口。
  - `optional/l4d2_slowdown_control.smx`（`3.0`，新增 `gamedata/l4d2_slowdown_control.txt`）：客户端可正确预测水中减速，改善高延迟手感；修复 Tank 被踢后水中减速整回合不恢复、开镜绕过水中减速、被 Jockey 骑乘且有虚血时移速偏快，以及 Tank 吃到 `90` 伤狙击后短暂两倍速。
  - `optional/l4d2_saferoom_detect.smx`（`0.0.9`）与 `configs/saferoominfo.txt`：`saferoominfo.txt` 未收录的地图现在会正确改用 `mapinfo.txt` 判断安全屋，并补充和修正多张三方图坐标；Anne 各模式的安全屋物品清理在这些地图上也会随之生效。保留本地 c4m1 第二处医疗包区域。
  - `optional/l4d_tank_control_eq.smx`（`0.0.31`）：新增 `tankcontrol_circular_tank_assignment`（默认 `0`）。开启后全队都当过 Tank 时，由最久没当的人开始下一轮，避免连续当 Tank；已按本地抽签池与内鬼 Tank 规则适配。
  - `optional/l4d2_ragdoll_tweaks.smx`（`1.2`）：普感尸体最多阻挡 `0.21` 秒，死亡动画结束或满 `0.5` 秒后淡出。`fixes/l4d2_si_sound_fixes.smx`（`1.1`）：特感死亡时语音会正常停止。`optional/l4d2_blind_infected.smx`（`1.2.4`）：空服直接加载救援图时，特感不再提前看到药。`cfg/cfgogl/deadman/mapinfo.txt`：修正一处失效的 `tank_ban_flow`。

### 2027年1月2日 清理 `infected_control` 旧版死分支并修复动态难度跨图查询锁与归档猴子语音定时器句柄

- `optional/AnneHappy/infected_control.smx`：现行刷特波次已统一由 `WaveDecider` 驱动（`!WaveDecider_IsActive()` 旧版手动开波分支恒不可达），移除 `wave_control.inc`、`runtime_state.inc`、`elevator_ride.inc` 与 `infected_control.sp` 中废弃的 `hSpawn`、`ScheduleNextWave`、`PauseSpawnTimer`、`UnpauseSpawnTimer`、`bShouldCheck`、`bPausedSpawnTimer` 与 `unpauseDelay` 状态及冗余暂停/乘梯钩子调用。
- `optional/AnneHappy/annehappy_dynamic_ai_difficulty.smx`（`2027.01.02.1`）：`OnMapEnd` 不再清零仍在途的 `g_bThresholdQueryInFlight` 锁（跨图在途期间新增的刷新请求改由 `g_bThresholdRefreshPending` 在当前查询链正常收尾后衔接执行），并将 `g_iThresholdDbGeneration` 传入全部 5 处异步 SQL 查询回调校验代数，避免滞后的旧代失败回调误关新连接。
- `optional/l4d2_unsilent_jockey.smx`（`0.8.1`）：为 `delayedJockeySound` 重复定时器补齐 `TIMER_FLAG_NO_MAPCHANGE`、`OnMapEnd` 句柄清零与自停 `Plugin_Stop` 时的 `g_hJockeySoundTimer[client] = null` 复位，修复历史归档版本加载该插件时潜在的悬空 Timer Handle 报错。
- `extend/sbpp_main.smx` 与 `extend/join.smx`（`1.9.7`）：移除 `sbpp_main.sp` 对外网 `sbpp.github.io` `Updater` 热更清单的自动注册，并将 `join.sp` 的自动更新严格收口为仅 `join_autoupdate 2` 订阅白名单私有插件清单（移除 `join_autoupdate 1` 公开清单订阅及私有清单更新后对 `optional/AnneHappy/infected_control.smx` 的冗余热重载），彻底禁用除私人插件外的所有热更新。
