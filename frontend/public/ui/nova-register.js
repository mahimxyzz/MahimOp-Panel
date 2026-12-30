/* Adds the sign-up link under the login form. The login page is a prebuilt bundle. */
(function () {
    'use strict';
    if (window.PterodactylUser || !(window.SiteConfiguration && window.SiteConfiguration.registration)) return;
    function signupLink() {
        const form = location.pathname === '/auth/login' && document.querySelector('#app form');
        const old = document.querySelector('.np-signup');
        if (!form) { if (old) old.remove(); return; }
        if (old) return;
        const p = Object.assign(document.createElement('p'), { className: 'np-signup', textContent: 'New here? ' });
        p.style.cssText = 'margin:0 0 16px;text-align:center;font-size:.875rem;color:rgb(var(--n300))';
        const a = Object.assign(document.createElement('a'), { href: '/auth/register', textContent: 'Create an account' });
        a.style.cssText = 'color:rgb(var(--al));font-weight:600';
        p.append(a);
        form.after(p);
    }
    new MutationObserver(signupLink).observe(document.body, { childList: true, subtree: true });
    signupLink();
})();
