GIFS = {}
REPOS = []
HUBLABEL = ""
FILES = {}

SHOTS = [
    dict(at="মুখে বলতে 10 second", kind="words", lines=[["মুখে", "বলতে", "১০ সেকেন্ড"], ["টাইপে", "১ মিনিট", "কেন?"]], gold={"১০ সেকেন্ড", "কেন?"}, size=132),
    dict(at="পরিচিত হোন AI Voice Dictator-এর", kind="screen", src="screens/home-latest.png", still=True, label="কথা বলেই লিখুন, নিজের নিয়ন্ত্রণে"),
    dict(at="বাংলায় বলুন English-এ বলুন", kind="screen", src="screens/setup-language-latest.png", still=True, label="বাংলা, English অথবা mixed-language dictation"),
    dict(at="ভাই production server-এর database", kind="screen", src="screens/demo-mixed.svg", still=True, label="Mixed-language demo"),
    dict(at="আজকে তিনটা কাজ", kind="screen", src="screens/demo-batch.svg", still=True, label="Regular mode demo"),
    dict(at="Live mode off থাকলে", kind="screen", src="screens/demo-batch.svg", still=True, label="Context-aware formatting"),
    dict(at="দ্রুত reply AI prompt", kind="screen", src="screens/demo-modes.svg", still=True, label="Live mode for speed"),
    dict(at="Live mode চালু করুন", kind="screen", src="screens/setup-live-latest.png", still=True, label="Live transcription"),
    dict(at="Email report documentation", kind="screen", src="screens/setup-live-latest.png", still=True, label="Regular mode: turn Live transcription off"),
    dict(at="দ্রুত লিখতে চান", kind="words", lines=[["SPEED", "OR"], ["FORMATTING?"]], gold={"SPEED", "FORMATTING?"}, size=145),
    dict(at="ইংরেজিতে email লিখতে সমস্যা", kind="screen", src="screens/setup-language-latest.png", still=True, label="বাংলায় বলুন, professional English-এ লিখুন"),
    dict(at="যে Windows app বা text", kind="screen", src="screens/home-latest.png", still=True, label="Focused Windows app receives the text"),
    dict(at="এই অ্যাপ ব্যবহারের জন্য", kind="words", lines=[["NO", "ACCOUNT"], ["NO", "MANDATORY"], ["SUBSCRIPTION"]], gold={"ACCOUNT", "SUBSCRIPTION"}, size=92),
    dict(at="ব্যবহার করুন নিজের Gemini API key", kind="screen", src="screens/setup-connection-latest.png", still=True, label="Your own Gemini API key"),
    dict(at="আমাদের কোনো middleman application server নেই", kind="screen", src="screens/demo-privacy.svg", still=True, label="No middleman application server"),
    dict(at="আপনার API key settings", kind="screen", src="screens/history-public.png", still=True, label="Local transcript history"),
    dict(at="Gemini quota model availability", kind="words", lines=[["ACCURACY", "AND", "QUOTA"], ["DEPEND", "ON", "GOOGLE"]], gold={"ACCURACY", "GOOGLE"}, size=104),
    dict(at="AI Voice Dictator", kind="words", lines=[["কথা", "আপনার"], ["ভাষা", "আপনার"], ["নিয়ন্ত্রণও", "আপনার"]], gold={"আপনার", "নিয়ন্ত্রণও"}, size=120),
    dict(at="Windows-এর জন্য আজই ডাউনলোড করুন", kind="words", lines=[["MICROSOFT STORE", "থেকে"], ["আজই", "ডাউনলোড করুন"]], gold={"STORE", "থেকে", "ডাউনলোড করুন"}, size=128),
]
