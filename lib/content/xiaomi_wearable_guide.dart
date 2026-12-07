// Generated from techpie_vela/docs/tutorials/connection-use/guide-content.json.
// Update the shared guide and run build_guide.py --phone-workspace PATH.

class XiaomiGuideItem {
  const XiaomiGuideItem({
    required this.id,
    required this.title,
    required this.body,
    required this.hint,
  });
  final String id;
  final String title;
  final String body;
  final String hint;
}

const xiaomiGuideUpdated = '2026-12-07';
const xiaomiGuideIntro = '先在小米运动健康配对，再在 TechPie 授权，最后验证同步。具体功能取决于手机端、腕端与设备系统版本。';
const xiaomiGuideFeedback = '反馈请附：手机型号与系统、穿戴设备型号与系统、两端 TechPie 版本、失败步骤，以及遮去账号和付款码的状态截图。';
const xiaomiGuidePrepare = <String>[
  '手机安装包含小米穿戴功能的配套 TechPie，腕端安装与机型对应的 TechPie。标准版手环、Pro 和圆表使用各自的安装包。',
  '在手机 TechPie 完成校园账号登录及所需第三方账号配置，先确认手机能看到课表、作业；使用消费码前，先确认手机校园卡页面可正常取码。',
  '打开手机蓝牙，保持手机和穿戴设备在附近；按系统提示授予小米运动健康需要的权限。',
];

const xiaomiGuideConnect = <XiaomiGuideItem>[
  XiaomiGuideItem(
    id: 'pair',
    title: '先在小米运动健康完成配对',
    body: '打开小米运动健康，绑定目标手环或手表，并确认设备在线、能够正常同步。已有正常绑定的设备直接继续。',
    hint: '只在系统蓝牙列表配对，还没有完成这里的设备绑定。',
  ),
  XiaomiGuideItem(
    id: 'install',
    title: '安装并打开腕端 TechPie',
    body: '使用你已在使用的安装工具，选择对应机型的 TechPie RPK 安装或覆盖更新。打开腕端 TechPie；首次启动先阅读隐私与数据说明，再按你的选择继续。',
    hint: '使用配套说明指定的手机版本与腕端包。升级通常直接覆盖安装；遇到问题先检查配套版本。',
  ),
  XiaomiGuideItem(
    id: 'add',
    title: '在手机 TechPie 添加设备条目',
    body: '进入“我的 → 穿戴设备”，点击右上角“+”，选择对应的小米机型，再打开该设备详情。已有条目时直接点开即可。',
    hint: '添加条目用于进入设置，不会代替小米运动健康的配对，也不代表已经连通。',
  ),
  XiaomiGuideItem(
    id: 'authorize',
    title: '刷新连接并申请通信授权',
    body: '在设备详情点击“刷新连接”。出现当前设备后，点击“申请通信授权”，并在实际出现的授权提示中确认。检查“小米运动健康”“当前设备”“通信授权”和“手环应用”四项。',
    hint: '同步时保持手机停留在该设备详情，并让腕端 TechPie 保持打开。当前手机版本离开设备详情会停止通信。',
  ),
  XiaomiGuideItem(
    id: 'verify',
    title: '验证消息往返，再同步数据',
    body:
        '点击“发送测试消息”，展开默认折叠的“最近通信”，确认“已收到 pong”。随后在腕端课表页点“同步”；切到“待办”页，再点“同步”读取作业。核对课程日期、名称或作业截止时间是否与手机一致。',
    hint: '测试消息已发送不等于已收到回复；服务显示已连接也不等于课表同步成功。',
  ),
];

const xiaomiGuideUse = <XiaomiGuideItem>[
  XiaomiGuideItem(
    id: 'schedule',
    title: '课表：翻日期，看课程',
    body: '在“课表”页查看课程、时间和地点，用“前一天 / 后一天”切换日期。首次使用或数据变化后，保持手机设备详情打开，在腕端点“同步”。',
    hint: '已同步且仍有效的缓存可断连查看。“待同步 / 尚未同步”不能当作当天无课。',
  ),
  XiaomiGuideItem(
    id: 'assignments',
    title: '待办：查看作业与详情',
    body: '切到“待办”页，点“同步”获取事项。点按事项查看完整内容与截止信息，使用设备的系统返回手势退出详情。',
    hint: '当前腕端事项为只读；完成或修改作业请回到相应手机平台操作。',
  ),
  XiaomiGuideItem(
    id: 'online',
    title: '消费码：手机生成后传到腕端',
    body:
        '先在手机校园卡页面确认当前卡已有有效离线支付授权。进入当前穿戴设备详情，手动开启“允许同步离线授权”并完成确认。保持手机设备详情和腕端 TechPie 打开；腕端没有有效本地凭证时，会自动请求手机生成消费码图片，转圈加载到图片显示后结束，并自动更新。',
    hint: '这里是手机用既有离线授权生码后传图，不是独立的在线支付接口；同一授权开关关闭时不提供该图片。手机传图与腕端本地生码是两条使用方式，看到图片不等于离线凭证已保存到腕端。',
  ),
  XiaomiGuideItem(
    id: 'offline',
    title: '离线码：主动同步，手动续期',
    body:
        '在手机当前设备详情中开启“允许同步离线授权”并确认后，点“同步离线授权”，或在腕端点“同步离线授权”发起请求。腕端收到有效凭证后，进入码页会自动本地生码，也可点“生成离线码 / 重新生成离线码”；此后可在断开手机时使用。到期后在手机点“续期手机授权”，并核对是否已经发送，必要时再次主动同步。次数受限的手机授权只能传图，不能下发离线凭证；页面会分别显示手机授权状态和手环同步结果。',
    hint:
        '授权开关默认关闭，打开设备页不会自动导出凭证。手机显示已发送不代表腕端已经持久保存；断开连接后仍能重新生成离线码，才完成这一使用方式的验证。旧手机版本若没有这些入口，需先更新配套手机版本，不能通过反复点击腕端生成按钮补齐手机功能。',
  ),
  XiaomiGuideItem(
    id: 'optional',
    title: '按需开启余额、提醒与考试专注',
    body: '余额共享需在支持该功能的手机端明确开启，只用于展示摘要。手机课前提醒在“我的”的相应设置中单独开启；腕端展示能力依版本而定。考试专注仅管理 TechPie 应用内提示。',
    hint: '通信授权、通知权限、余额共享和离线授权分别控制。考试专注不等于系统勿扰，也不保证应用关闭后准点触发。',
  ),
];

const xiaomiGuideFaq = <XiaomiGuideItem>[
  XiaomiGuideItem(
    id: 'no-entry',
    title: '手机没有“穿戴设备”或小米入口',
    body: '确认使用 Android 端，并安装配套说明指定的 TechPie 版本。不同公开版或联调版的功能可能不同；只更新腕端不会为旧手机 App 增加入口。',
    hint: '先核对安装包来源与版本。',
  ),
  XiaomiGuideItem(
    id: 'disconnected',
    title: '一直“未连接”，或找不到当前设备',
    body: '先打开小米运动健康，确认目标设备在线；再回到 TechPie 的设备详情点“刷新连接”。检查蓝牙、系统权限及应用是否被停用，并让腕端 TechPie 保持打开。',
    hint: '优先按此顺序排查，不要先解除绑定、卸载或清空数据。',
  ),
  XiaomiGuideItem(
    id: 'unauthorized',
    title: '通信未授权，或测试按钮不能点',
    body: '等刷新连接完成，先确认已识别当前设备，再申请通信授权并完成提示。如果页面另外显示通知权限，测试通知还需对应授权；通知授权不能代替通信授权。',
    hint: '授权超时或拒绝后，可回到设备详情重试。',
  ),
  XiaomiGuideItem(
    id: 'no-pong',
    title: '手环应用“未确认 / 未安装”，或收不到 pong',
    body: '确认腕端安装并打开了对应机型的 TechPie，手机端与腕端属于同一配套发布组合，再刷新、授权和测试。若服务报签名或注册错误，保留错误信息交给开发者核对。',
    hint: '不要通过随意换包名、重签名或清数据来碰运气。',
  ),
  XiaomiGuideItem(
    id: 'signature',
    title: '出现“-6 / 签名校验失败 / 未注册”',
    body: '这是应用身份校验问题。请提供手机与腕端版本、设备型号和完整错误提示，由开发者核对配套包名、证书及小米平台登记。反复申请权限通常不能解决。',
    hint: '保留现有配对和数据。',
  ),
  XiaomiGuideItem(
    id: 'empty',
    title: '已收到 pong，但课表或待办为空 / 没更新',
    body: '先在手机确认对应日期与账号下的数据正常，再回到设备详情，分别在腕端课表页和待办页点“同步”。若仍不更新，核对两端配套版本及手机、腕端时间。',
    hint: 'pong 只验证消息往返，不证明校园数据已取到或被腕端应用。',
  ),
  XiaomiGuideItem(
    id: 'no-code',
    title: '消费码加载失败，或离线授权未同步',
    body:
        '先在手机校园卡页面确认当前卡的离线支付授权有效，再到设备详情检查“允许同步离线授权”是否已经手动确认。手机生码图片和凭证同步都受该开关控制；保持两端应用打开并检查通信和时间。授权过期时手动续期，腕端尚未收到凭证时再次主动同步；开通或续期时还需手机相应服务可用。',
    hint: '收到 pong、看到手机传来的码图或手机显示已发送，都不等于腕端离线凭证已保存。反馈时不要附有效付款码、离线授权或私钥。',
  ),
];
