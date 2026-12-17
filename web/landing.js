(function(){
  var h=document.getElementById('top');
  function onScroll(){ if(window.scrollY>8){h.classList.add('scrolled')}else{h.classList.remove('scrolled')} }
  window.addEventListener('scroll',onScroll,{passive:true}); onScroll();
  var els=document.querySelectorAll('.reveal');
  if(!('IntersectionObserver' in window)){els.forEach(function(e){e.classList.add('in')});return;}
  var io=new IntersectionObserver(function(entries){entries.forEach(function(en){if(en.isIntersecting){en.target.classList.add('in');io.unobserve(en.target)}})},{threshold:.12});
  els.forEach(function(e){io.observe(e)});
})();
