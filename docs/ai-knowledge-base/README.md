# AI 知识库索引

本目录是供 AI 助手与新成员使用的结构化知识,内容必须与代码保持同步。
**规则:每次改动架构/接口/规范,先更新本知识库,再改代码。**

| 文件 | 内容 | 何时更新 |
|---|---|---|
| [conventions.md](conventions.md) | 代码规范、命名、目录约定、提交规范 | 规范变化时 |
| [domain-model.md](domain-model.md) | 领域模型、实体关系、状态机 | 加表/改模型时 |
| [api-spec.md](api-spec.md) | API 契约(端点、参数、响应) | 增改接口时 |
| [architecture-decisions.md](architecture-decisions.md) | 架构决策记录(ADR) | 做出/推翻决策时 |
| [runbook.md](runbook.md) | 常见操作:启动、排错、部署 | 运维经验沉淀 |

## 给 AI 助手的使用提示

1. 写代码前先读 `conventions.md` 与相关 ADR,遵循既有模式。
2. 新增接口必须先在 `api-spec.md` 登记,响应遵循统一包裹格式。
3. 新增数据表必须先在 `domain-model.md` 登记,并写 Flyway 迁移。
4. 发现文档与代码不一致时,以代码为准并在回复中指出,然后修正文档。
5. 不要引入未经 ADR 记录的重大技术栈变更。
