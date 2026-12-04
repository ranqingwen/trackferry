/** 安卓应用（WebView 套壳）为了不掉帧把所有毛玻璃关了，半透明的底色就直接透出后面的页面。
    在那里给 <html> 记上 flat，样式表据此换成不透明的底色，水波折射也不开。 */
export const flat = typeof window !== 'undefined' && 'TrackFerryApp' in window;
if (flat) document.documentElement.classList.add('flat');
