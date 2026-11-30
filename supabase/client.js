// 蔬知 · Supabase 客户端封装
// 依赖：config.js（window.SHUZHI_SUPABASE）与 CDN 上的 supabase-js（UMD 全局 supabase）
// 设计原则：配置缺失或任何请求失败都不能抛出未捕获异常，各页面通过 window.SB_READY 判断是否启用后端。
(function () {
    "use strict";

    var cfg = window.SHUZHI_SUPABASE || { url: "", anonKey: "" };
    var hasCfg = typeof cfg.url === "string" && cfg.url.trim() !== "" &&
                 typeof cfg.anonKey === "string" && cfg.anonKey.trim() !== "";

    window.sb = null;
    window.SB_READY = false;

    // ===== 1. 创建全局客户端 =====
    if (hasCfg && typeof supabase !== "undefined" && typeof supabase.createClient === "function") {
        try {
            window.sb = supabase.createClient(cfg.url.trim(), cfg.anonKey.trim());
            window.SB_READY = true;
            console.info("[蔬知] Supabase 已启用，将从数据库读取数据。");
        } catch (e) {
            window.SB_READY = false;
            console.warn("[蔬知] Supabase 客户端初始化失败，回退本地 JSON 数据：", e);
        }
    } else {
        console.info("[蔬知] 未配置 Supabase，使用本地 JSON 数据。");
    }

    // ===== 2. 内部工具 =====

    // 图片地址解析：http 直用；images/、assets/、/ 开头的本地路径直用；
    // 其余视为 Storage 桶内的对象路径，拼成公开 URL。
    function resolveImage(path) {
        if (!path) return "";
        var p = String(path).trim();
        if (!p) return "";
        if (/^https?:\/\//i.test(p)) return p;
        if (p.indexOf("images/") === 0 || p.indexOf("assets/") === 0 || p.charAt(0) === "/") return p;
        if (window.sb && cfg.url) {
            return cfg.url.replace(/\/+$/, "") + "/storage/v1/object/public/vegetable-images/" + p.replace(/^\/+/, "");
        }
        return p;
    }

    // 把以空格分隔的文本切成数组（兼容旧数据）
    function splitList(text) {
        if (!text) return [];
        return String(text).split(/[\s，,、]+/).filter(function (s) { return s; });
    }

    // nutrition/benefits/compatible 在数据库里是 Postgres 数组（text[]），已是数组直接使用；
    // 兼容早期以空格分隔的文本形式。
    function toArray(v) {
        if (Array.isArray(v)) return v;
        return splitList(v);
    }

    // ===== 3. 全局工具函数 =====

    // 查 vegetables（带分类名）+ food_conflicts，映射成前端原格式（desc / funFact / incompatible 等）
    window.sbGetVegetables = async function () {
        if (!window.SB_READY || !window.sb) return null;
        try {
            var res = await window.sb
                .from("vegetables")
                .select("*, categories(name, emoji)")
                .order("id", { ascending: true });
            if (res.error) throw res.error;

            var rows = res.data || [];
            if (!rows.length) return [];

            // 相克关系：按 veg_id 分组
            var conflictMap = {};
            try {
                var cf = await window.sb.from("food_conflicts").select("veg_id, food_name, reason");
                if (cf.error) throw cf.error;
                (cf.data || []).forEach(function (r) {
                    if (!conflictMap[r.veg_id]) conflictMap[r.veg_id] = [];
                    conflictMap[r.veg_id].push({ food: r.food_name, reason: r.reason || "" });
                });
            } catch (e) {
                console.warn("[蔬知] 读取相克关系失败，已跳过：", e);
            }

            return rows.map(function (r) {
                return {
                    id: r.id,
                    name: r.name,
                    category: (r.categories && r.categories.name) || "",
                    emoji: r.emoji || "",
                    gradient: r.gradient || "linear-gradient(135deg, #2ecc71 0%, #27ae60 100%)",
                    image: resolveImage(r.image_path),
                    alias: r.alias || "",
                    origin: r.origin || "",
                    season: r.season || "",
                    desc: r.description || "",
                    nutrition: toArray(r.nutrition),
                    benefits: toArray(r.benefits),
                    compatible: toArray(r.compatible),
                    incompatible: conflictMap[r.id] || [],
                    tips: r.tips || "",
                    cooking: r.cooking || "",
                    funFact: r.fun_fact || ""
                };
            });
        } catch (e) {
            console.warn("[蔬知] 从 Supabase 读取蔬菜失败，将回退本地 JSON：", e);
            return null;
        }
    };

    // 当前登录用户
    window.sbGetCurrentUser = async function () {
        if (!window.SB_READY || !window.sb) return null;
        try {
            var res = await window.sb.auth.getUser();
            if (res.error) throw res.error;
            return res.data ? res.data.user : null;
        } catch (e) {
            console.warn("[蔬知] 获取登录用户失败：", e);
            return null;
        }
    };

    // 查询用户资料（role / nickname 等）
    window.sbGetProfile = async function (userId) {
        if (!window.SB_READY || !window.sb || !userId) return null;
        try {
            var res = await window.sb
                .from("profiles")
                .select("id, username, nickname, role")
                .eq("id", userId)
                .maybeSingle();
            if (res.error) throw res.error;
            return res.data || null;
        } catch (e) {
            console.warn("[蔬知] 获取用户资料失败：", e);
            return null;
        }
    };

    // 记录一次答题成绩（仅登录用户；失败不影响游戏流程）
    window.sbAddQuizRecord = async function (vegId, score, streak) {
        if (!window.SB_READY || !window.sb) return false;
        try {
            var user = await window.sbGetCurrentUser();
            if (!user) return false;
            var res = await window.sb.from("quiz_records").insert({
                user_id: user.id,
                veg_id: (vegId && Number(vegId)) ? Number(vegId) : null,
                score: Number(score) || 0,
                streak: Number(streak) || 0
            });
            if (res.error) throw res.error;
            return true;
        } catch (e) {
            console.warn("[蔬知] 保存答题记录失败（不影响游戏）：", e);
            return false;
        }
    };

    // 供管理后台复用：把 image_path 解析成可访问的图片地址
    window.sbImageUrl = resolveImage;
})();
