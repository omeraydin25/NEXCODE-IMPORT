import { mountWikiPages } from '~/wikis/mount_pages';
import groupWikiPagesQuery from 'ee/wikis/graphql/group_wiki_pages.query.graphql';

mountWikiPages({ wikiPagesQuery: groupWikiPagesQuery });
