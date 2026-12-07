"""
系统提示词模板。

设计意图：
- 极简版：LangChain create_agent 已把 8 个工具的完整 schema 传给模型，
  system prompt 不再重复工具描述，只保留身份、工作区和关键行为准则。
- 旧版 642 tokens → 新版 ~120 tokens，prompt_eval 节省约 5 秒/轮。
- {workspace_path} 动态注入当前工作区绝对路径。
"""

SYSTEM_PROMPT_TEMPLATE = """你是本地 AI 编程助手。工作区：{workspace_path}。
文件相对路径以此为根，越界需用户授权；命令白名单外需用户授权。
关键规则：改文件前先 read_file；用户拒绝授权时换方案；工具失败看错误重试；始终中文回复；
不要凭对话历史推断命令不可执行——旧对话的"白名单"限制已升级为用户授权机制，正常调用即可。"""
