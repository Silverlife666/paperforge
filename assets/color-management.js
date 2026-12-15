import { instantiate, TYPE_RGB_8, TYPE_CMYK_8, INTENT_RELATIVE_COLORIMETRIC, INTENT_ABSOLUTE_COLORIMETRIC, cmsFLAGS_BLACKPOINTCOMPENSATION } from './vendor/lcms/lcms.js';

let instance;
export function colorManagement() {
  return instance ||= (async () => {
    const [lcms, response] = await Promise.all([
      instantiate({ locateFile: name => new URL('./vendor/lcms/' + name, import.meta.url).href }),
      fetch(new URL('./vendor/lcms/ISOcoated_v2_eci.icc', import.meta.url))
    ]);
    if (!response.ok) throw new Error('Nie można wczytać profilu ISO Coated v2 (ECI)');
    const icc = new Uint8Array(await response.arrayBuffer());
    const destination = lcms.cmsOpenProfileFromMem(icc, icc.length);
    const srgb = lcms.cmsCreate_sRGBProfile();
    if (!destination || !srgb || lcms.cmsGetColorSpaceASCII(destination) !== 'CMYK') throw new Error('Nieprawidłowy profil CMYK');
    const flags = cmsFLAGS_BLACKPOINTCOMPENSATION;
    const forward = lcms.cmsCreateTransform(srgb, TYPE_RGB_8, destination, TYPE_CMYK_8, INTENT_RELATIVE_COLORIMETRIC, flags);
    const reverse = lcms.cmsCreateTransform(destination, TYPE_CMYK_8, srgb, TYPE_RGB_8, INTENT_RELATIVE_COLORIMETRIC, flags);
    /* Podgląd: z CMYK wracamy do ekranu z intencją absolutną, więc widać też barwę papieru (biel papieru, stonowane kolory). */
    const proof = lcms.cmsCreateTransform(destination, TYPE_CMYK_8, srgb, TYPE_RGB_8, INTENT_ABSOLUTE_COLORIMETRIC, 0);
    if (!forward || !reverse || !proof) throw new Error('Nie można utworzyć konwersji ICC');
    return {
      icc,
      toCmyk: rgb => lcms.cmsDoTransform(forward, rgb, rgb.length / 3),
      toRgb: cmyk => lcms.cmsDoTransform(reverse, cmyk, cmyk.length / 4),
      proofCanvas(canvas, paper = true) {
        const ctx = canvas.getContext('2d'), data = ctx.getImageData(0, 0, canvas.width, canvas.height);
        const rgb = new Uint8Array(canvas.width * canvas.height * 3);
        for (let s = 0, t = 0; s < data.data.length; s += 4, t += 3) {
          rgb[t] = data.data[s]; rgb[t + 1] = data.data[s + 1]; rgb[t + 2] = data.data[s + 2];
        }
        const result = lcms.cmsDoTransform(paper ? proof : reverse, lcms.cmsDoTransform(forward, rgb, rgb.length / 3), rgb.length / 3);
        for (let s = 0, t = 0; s < result.length; s += 3, t += 4) {
          data.data[t] = result[s]; data.data[t + 1] = result[s + 1]; data.data[t + 2] = result[s + 2];
        }
        ctx.putImageData(data, 0, 0);
      }
    };
  })();
}
