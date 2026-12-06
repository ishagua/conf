<script>
(function () {
    const PUBLIC_KEY = 'mdw_VKnD0mTTJfbLOIWVquDlww';
    const WIDGET_URL = 'https://cdn.minidesk.ai/widget/current/widget.js';

    let initialized = false;
    let lastEmail = null;

    // 设置 MiniDesk 访客邮箱
    function setMiniDeskEmail(email) {
        if (!email) return;

        email = email.trim();

        if (!email) return;

        window.miniDesk = window.miniDesk || {};
        window.miniDesk.visitor = Object.assign(
            {},
            window.miniDesk.visitor || {},
            { email: email }
        );

        if (email !== lastEmail) {
            lastEmail = email;
            console.log('[MiniDesk] 已同步 Xboard 用户邮箱:', email);
        }

        // 获取邮箱后加载客服组件
        loadMiniDesk();
    }

    // 从 Xboard 页面提取邮箱（电脑和平板备用）
    function findXboardEmail() {
        const emailRegex =
            /[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i;

        const buttons = document.querySelectorAll('button.n-button');

        for (const button of buttons) {
            const match = (button.innerText || '').match(emailRegex);

            if (match) return match[0].trim();
        }

        return null;
    }

    function syncEmailFromDom() {
        const email = findXboardEmail();

        if (email) {
            setMiniDeskEmail(email);
        }
    }

    // 加载 MiniDesk 客服组件
    function loadMiniDesk() {
        if (initialized) return;

        initialized = true;

        const existing = document.querySelector(
            'script[src="' + WIDGET_URL + '"]'
        );

        if (existing) {
            console.log('[MiniDesk] 检测到已有客服脚本');
            return;
        }

        const widgetScript = document.createElement('script');

        widgetScript.async = true;
        widgetScript.src = WIDGET_URL;
        widgetScript.dataset.publicKey = PUBLIC_KEY;

        widgetScript.onload = function () {
            console.log('[MiniDesk] 客服组件脚本加载成功');
        };

        widgetScript.onerror = function () {
            console.error('[MiniDesk] 客服组件脚本加载失败');
            initialized = false;
        };

        document.body.appendChild(widgetScript);

        console.log('[MiniDesk] 客服组件开始加载');
    }

    // 监听 Xboard 用户信息 XHR
    function installXboardXHRListener() {
        const originalOpen = XMLHttpRequest.prototype.open;
        const originalSend = XMLHttpRequest.prototype.send;

        XMLHttpRequest.prototype.open = function (method, url) {
            this.__miniDeskUrl = String(url);

            return originalOpen.apply(this, arguments);
        };

        XMLHttpRequest.prototype.send = function () {
            const url = this.__miniDeskUrl || '';

            if (/\/api\/v1\/user\/info(?:\?|$)/.test(url)) {
                this.addEventListener('load', function () {
                    if (this.status < 200 || this.status >= 300) return;

                    try {
                        let result;

                        if (this.responseType === 'json') {
                            result = this.response;
                        } else {
                            result = JSON.parse(this.responseText);
                        }

                        const email = result?.data?.email;

                        if (email) {
                            console.log('[MiniDesk] 已从 Xboard 用户 API 获取邮箱');
                            setMiniDeskEmail(email);
                        }
                    } catch (error) {
                        console.warn('[MiniDesk] 用户信息解析失败');
                    }
                });
            }

            return originalSend.apply(this, arguments);
        };

        console.log('[MiniDesk] Xboard XHR 监听器已安装');
    }

    // 必须先安装监听器，再等待 Xboard 用户信息请求
    installXboardXHRListener();

    // 先尝试从页面读取邮箱
    syncEmailFromDom();

    // 监听页面变化
    const observer = new MutationObserver(function () {
        syncEmailFromDom();
    });

    observer.observe(document.documentElement, {
        childList: true,
        subtree: true,
        characterData: true
    });

    // 定期检查页面邮箱
    setInterval(syncEmailFromDom, 1000);

    // 最多等待 5 秒，避免邮箱接口异常时客服组件不加载
    setTimeout(function () {
        if (!initialized) {
            console.warn('[MiniDesk] 未获取到邮箱，先加载客服组件');
            loadMiniDesk();
        }
    }, 5000);

})();
</script>
