"""星辰首发 12 套装扮的元数据与样式表（唯一事实来源）。

`generate_starter.py` 用它生成素材并打包到 `decorations/index.json`；
客户端 `kBuiltInStarterDecorations` 与这里保持一致，由单测对照检查。
颜色格式 `#RRGGBB` 或 `#AARRGGBB`（前两位为透明度）；`gradientAngle` 以度为单位，
自 +x 轴顺时针，0 为自左向右、45 为自左上向右下、90 为自上向下。
"""

AUTHOR = '星辰官方'

STARTER = [
    # ---------------------------------------------------------------- 头像框
    dict(
        id='frame:starlight_ring', category='avatarFrame', name='星辉微环',
        description='纤细珠光星环，点缀三颗细闪，日常通勤也不喧宾夺主。',
        price=0, rarity='classic', asset=False,
        style=dict(
            motif='stars',
            gradient=['#F6C85F', '#F29BC5', '#8EC5FF', '#F6C85F'],
            glowColor='#66F6C85F', glowBlur=8, accentColor='#FFFFFF',
            dark=dict(gradient=['#FFEBA8', '#FFC2E2', '#B5D8FF', '#FFEBA8'],
                      glowColor='#88FFE9A8'),
        ),
    ),
    dict(
        id='frame:sakura_petal', category='avatarFrame', name='樱风花环',
        description='微风卷起的樱花瓣沿头像半环飘落，柔粉渐变细环收边。',
        price=30, rarity='featured', asset=True,
        style=dict(
            motif='petals',
            gradient=['#FFB7D1', '#FF8FB8', '#FFD0E1', '#FFB7D1'],
            glowColor='#55FF8FB8', glowBlur=8, accentColor='#FFFFFF',
        ),
    ),
    dict(
        id='frame:aurora_prism', category='avatarFrame', name='雾光棱镜',
        description='极光色环绕双层光圈，三枚棱镜光斑折射出薄雾流光。',
        price=60, rarity='featured', asset=True,
        style=dict(
            motif='prism',
            gradient=['#7AE7C7', '#8FB8FF', '#C79BFF', '#FFA8E0', '#7AE7C7'],
            glowColor='#5598B8FF', glowBlur=10, accentColor='#FFFFFF',
        ),
    ),
    dict(
        id='frame:golden_film', category='avatarFrame', name='鎏金胶片',
        description='金属质感的鎏金细环外缘缠绕胶片齿孔，像一帧被点亮的电影。',
        price=120, rarity='limited', asset=True,
        style=dict(
            motif='film',
            gradient=['#FFE08A', '#E7B04A', '#FFF3C4', '#C98F2E', '#FFE08A'],
            glowColor='#55E7B04A', glowBlur=8, accentColor='#FFF3C4',
        ),
    ),
    # ---------------------------------------------------------------- 个人卡面
    dict(
        id='card:mist_velvet', category='profileCard', name='轻雾丝绒',
        description='薄雾般的丝绒底色，随浅深色自动切换，安静耐看。',
        price=0, rarity='classic', asset=False,
        style=dict(
            motif='velvet',
            gradient=['#EEF0F8', '#DDE2F2', '#E9DFF0'], gradientAngle=30,
            borderColor='#33FFFFFF', borderWidth=1, radius=24,
            textColor='#2A2F45', accentColor='#FFFFFF',
            dark=dict(gradient=['#2B2F44', '#262A3C', '#33304A'],
                      textColor='#F1F2FA', borderColor='#26FFFFFF'),
        ),
    ),
    dict(
        id='card:sakura_pearl', category='profileCard', name='樱雾珠光',
        description='樱粉雾面叠加珠光流彩，左侧留白让昵称清晰可读。',
        price=40, rarity='featured', asset=True,
        style=dict(
            motif='pearl',
            gradient=['#FFE3EE', '#FFD0E2', '#F4DDF6'], gradientAngle=20,
            borderColor='#55FFFFFF', borderWidth=1, radius=24,
            textColor='#5A2340', accentColor='#FFFFFF',
        ),
    ),
    dict(
        id='card:midnight_cinema', category='profileCard', name='星幕夜场',
        description='深蓝影院夜幕缀满星轨与金色微光，像坐在首映夜的第一排。',
        price=80, rarity='featured', asset=True,
        style=dict(
            motif='cinema',
            gradient=['#0E1330', '#1C1F4A', '#2B2760'], gradientAngle=20,
            borderColor='#33FFE9A8', borderWidth=1, radius=24,
            textColor='#F3F1FF', accentColor='#FFE9A8',
        ),
    ),
    dict(
        id='card:aurora_sky', category='profileCard', name='极光漫游',
        description='薄雾极光在夜空缓缓漫游，青绿与洋红交织的柔和光幕。',
        price=120, rarity='limited', asset=True,
        style=dict(
            motif='aurora',
            gradient=['#12324A', '#1B5E6B', '#3B3F8F'], gradientAngle=20,
            borderColor='#338FFFD9', borderWidth=1, radius=24,
            textColor='#F0FBFF', accentColor='#8FFFD9',
        ),
    ),
    # ---------------------------------------------------------------- 聊天气泡
    dict(
        id='bubble:cloud_soft', category='chatBubble', name='云朵轻语',
        description='像云一样柔软的浅色气泡，深色模式自动转为雾蓝。',
        price=0, rarity='classic', asset=False,
        style=dict(
            motif='cloud',
            gradient=['#FFFFFF', '#EEF3FB'], gradientAngle=60,
            borderColor='#335A7FBF', borderWidth=1, radius=18,
            glowColor='#22A8C4F0', glowBlur=10,
            textColor='#243047', accentColor='#A8C4F0',
            dark=dict(gradient=['#3A4256', '#323A4D'], borderColor='#26FFFFFF',
                      glowColor='#00000000', textColor='#EEF2FA'),
        ),
    ),
    dict(
        id='bubble:sakura_whisper', category='chatBubble', name='樱粉蜜语',
        description='蜜桃樱粉渐变，细描边微微发光，适合说悄悄话。',
        price=30, rarity='featured', asset=False,
        style=dict(
            motif='sakura',
            gradient=['#FFD9E8', '#FFC6DD'], gradientAngle=60,
            borderColor='#66FF8FBF', borderWidth=1, radius=18,
            glowColor='#44FF9CC2', glowBlur=10,
            textColor='#5B1F3E', accentColor='#FF9CC2',
            dark=dict(gradient=['#5A2A44', '#4B2840'], borderColor='#55FF9CC2',
                      textColor='#FFE6F1'),
        ),
    ),
    dict(
        id='bubble:starlight_glass', category='chatBubble', name='星辉晶幕',
        description='半透明星幕晶面，细白描边折射微光。',
        price=60, rarity='featured', asset=False,
        style=dict(
            motif='glass',
            gradient=['#DCE6FF', '#EEE6FF'], gradientAngle=60,
            borderColor='#55789AE6', borderWidth=1, radius=18,
            glowColor='#443E5BFF', glowBlur=12,
            textColor='#1E2A55', accentColor='#FFFFFF',
            dark=dict(gradient=['#CC2A3566', '#CC3B2F73'], borderColor='#66BFD0FF',
                      glowColor='#553E5BFF', textColor='#F2F4FF'),
        ),
    ),
    dict(
        id='bubble:aurora_ribbon', category='chatBubble', name='极光彩带',
        description='青绿、天蓝、藕紫三色极光彩带，深色模式更加通透。',
        price=100, rarity='limited', asset=False,
        style=dict(
            motif='ribbon',
            gradient=['#C8F5E8', '#C9DCFF', '#E6D2FF'], gradientAngle=30,
            borderColor='#66FFFFFF', borderWidth=1, radius=18,
            glowColor='#5578E0C8', glowBlur=12,
            textColor='#1B3350', accentColor='#78E0C8',
            dark=dict(gradient=['#1E5A57', '#2B4C8F', '#5A3A8F'],
                      textColor='#F0FBFF'),
        ),
    ),
]
